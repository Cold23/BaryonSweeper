import Darwin
import Foundation
import Testing
@testable import SweeperCore

/// Runs the real service loop on a pseudo-terminal. The test plays the PSP and the adapter:
/// it echoes everything the sweeper writes, the way the one-wire adapter's diode does, and
/// sends syscon requests.
@Suite(.serialized) struct SweeperTests {
    final class Bus {
        let master: Int32
        let slave: Int32
        let path: String
        let echoes: Bool

        init(echoes: Bool = true) throws {
            var master: Int32 = 0, slave: Int32 = 0
            var name = [CChar](repeating: 0, count: 128)
            guard openpty(&master, &slave, &name, nil, nil) == 0 else { throw SweeperError("openpty failed") }
            self.master = master
            self.slave = slave
            path = String(cString: name)
            self.echoes = echoes
            _ = fcntl(master, F_SETFL, O_NONBLOCK)
        }

        deinit {
            closeMaster()
            Darwin.close(slave)
        }

        private var masterOpen = true
        func closeMaster() {
            if masterOpen { Darwin.close(master); masterOpen = false }
        }

        /// What the sweeper sent, until `count` bytes arrived or `timeout` passed.
        func read(_ count: Int, timeout: TimeInterval = 3) -> [UInt8] {
            var got: [UInt8] = []
            let deadline = Date().addingTimeInterval(timeout)
            while got.count < count, Date() < deadline {
                var pfd = pollfd(fd: master, events: Int16(POLLIN), revents: 0)
                guard poll(&pfd, 1, 20) > 0 else { continue }
                var buffer = [UInt8](repeating: 0, count: 512)
                let n = Darwin.read(master, &buffer, buffer.count)
                guard n > 0 else { continue }
                let chunk = Array(buffer[0..<n])
                got += chunk
                if echoes { send(chunk) }
            }
            return got
        }

        func send(_ bytes: [UInt8]) {
            _ = bytes.withUnsafeBytes { Darwin.write(master, $0.baseAddress, $0.count) }
        }
    }

    final class Recorder: @unchecked Sendable {
        private let lock = NSLock()
        private var events: [Sweeper.Event] = []

        func record(_ event: Sweeper.Event) { lock.withLock { events.append(event) } }

        var states: [Sweeper.State] {
            lock.withLock { events.compactMap { if case .state(let s) = $0 { s } else { nil } } }
        }

        var lines: [String] {
            lock.withLock { events.compactMap { if case .log(_, let text) = $0 { text } else { nil } } }
        }

        @discardableResult
        func wait(for state: Sweeper.State, timeout: TimeInterval = 3) -> Bool {
            let deadline = Date().addingTimeInterval(timeout)
            while Date() < deadline {
                if states.contains(state) { return true }
                Thread.sleep(forTimeInterval: 0.01)
            }
            return false
        }
    }

    static let echoProbe = Array("The quick brown fox jumps over the lazy dog. 1234567890\n".utf8)

    func startSweeper(on bus: Bus, mode: BatteryMode = .service) throws -> (Sweeper, Recorder) {
        let recorder = Recorder()
        let sweeper = Sweeper(path: bus.path, serial: try mode.serialBytes()) { recorder.record($0) }
        sweeper.start()
        return (sweeper, recorder)
    }

    @Test func servesThePSPThroughASerialPort() throws {
        let bus = try Bus()
        let (sweeper, recorder) = try startSweeper(on: bus)
        defer { sweeper.stop() }

        #expect(bus.read(Self.echoProbe.count) == Self.echoProbe)
        #expect(recorder.wait(for: .waitingForPSP))

        for (request, reply) in EmulatorTests.pysweeperService {
            let expected = bytes(reply)
            bus.send(bytes(request))
            #expect(bus.read(expected.count) == expected, "request \(request)")
        }
        #expect(recorder.states.contains(.talking))
        #expect(recorder.states.contains(.authenticated(key: 0xD9)))
        #expect(recorder.lines.contains("PSP →  5A 02 0C 97  (serial number)"))
        #expect(recorder.lines.contains("     ← A5 06 06 FF FF FF FF 52"))

        sweeper.stop()
        #expect(recorder.wait(for: .stopped(error: nil)))
    }

    @Test func noiseAndBrokenPacketsDoNotBlockTheService() throws {
        let bus = try Bus()
        let (sweeper, recorder) = try startSweeper(on: bus, mode: .normal)
        defer { sweeper.stop() }
        _ = bus.read(Self.echoProbe.count)
        #expect(recorder.wait(for: .waitingForPSP))

        bus.send(bytes("00FF5AFF01"))   // a 5A that claims 255 bytes and never finishes
        Thread.sleep(forTimeInterval: 0.2)
        bus.send(bytes("5A020C97"))
        #expect(bus.read(8) == bytes("A50606123456783A"))
        #expect(recorder.lines.contains { $0.hasPrefix("Noise: ") })
        #expect(!recorder.lines.contains(Sweeper.lowLineAdvice))
    }

    /// What a real PSP-3000 did with only the charger connected: one 00 byte as the data line
    /// dropped to 0 V, then silence.
    @Test func explainsADataLineHeldLow() throws {
        let bus = try Bus()
        let (sweeper, recorder) = try startSweeper(on: bus)
        defer { sweeper.stop() }
        _ = bus.read(Self.echoProbe.count)
        #expect(recorder.wait(for: .waitingForPSP))

        bus.send([0x00])
        let deadline = Date().addingTimeInterval(2)
        while Date() < deadline, !recorder.lines.contains(Sweeper.lowLineAdvice) { Thread.sleep(forTimeInterval: 0.01) }
        #expect(recorder.lines.contains("Noise: 00"))
        #expect(recorder.lines.filter { $0 == Sweeper.lowLineAdvice }.count == 1)
    }

    @Test func stopsWhenTheAdapterDoesNotEcho() throws {
        let bus = try Bus(echoes: false)
        let (sweeper, recorder) = try startSweeper(on: bus)
        defer { sweeper.stop() }
        _ = bus.read(Self.echoProbe.count)
        let deadline = Date().addingTimeInterval(3)
        while Date() < deadline, !recorder.states.contains(where: { if case .stopped = $0 { true } else { false } }) {
            Thread.sleep(forTimeInterval: 0.01)
        }
        let stopped = recorder.states.last
        guard case .stopped(let error?) = stopped else {
            Issue.record("expected an echo failure, got \(String(describing: stopped))")
            return
        }
        #expect(error.hasPrefix("No echo from the adapter."))
        #expect(!recorder.states.contains(.waitingForPSP))
    }

    @Test func reportsAnUnpluggedAdapter() throws {
        let bus = try Bus()
        let recorder = Recorder()
        let sweeper = Sweeper(path: bus.path, serial: try BatteryMode.service.serialBytes()) { recorder.record($0) }
        sweeper.reconnectTimeout = 0.5
        sweeper.start()
        defer { sweeper.stop() }
        _ = bus.read(Self.echoProbe.count)
        #expect(recorder.wait(for: .waitingForPSP))

        bus.closeMaster()
        #expect(recorder.wait(for: .reconnecting))
        // A pseudo-terminal whose other end closed reopens but hangs up at once, like a USB adapter
        // that keeps browning out. The service must still give up.
        #expect(recorder.wait(for: .stopped(error: "The adapter stayed disconnected for 0.5 seconds, so the service stopped.")))
        #expect(recorder.lines.filter { $0.hasPrefix("The adapter disconnected.") }.count == 1)
    }
}
