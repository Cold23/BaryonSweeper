import Foundation
import os

/// Runs the battery emulator on a serial port on its own thread, like pysweeper's service loop.
public final class Sweeper: @unchecked Sendable {
    public enum State: Equatable, Sendable {
        case checkingAdapter
        case waitingForPSP
        case talking
        case authenticated(key: UInt8)
        case reconnecting
        case stopped(error: String?)
    }

    public enum LogKind: Sendable {
        case info, success, warning, error
        /// A packet seen on the bus, or bytes that were not a packet.
        case request, response, noise
    }

    public enum Event: Sendable {
        case state(State)
        case log(LogKind, String)
    }

    public let path: String
    public let serial: [UInt8]
    /// How long the adapter may stay unplugged before the service gives up.
    public var reconnectTimeout: TimeInterval = 10
    private let onEvent: @Sendable (Event) -> Void
    private let stopRequested = OSAllocatedUnfairLock(initialState: false)
    private var thread: Thread?

    public init(path: String, serial: [UInt8], onEvent: @escaping @Sendable (Event) -> Void) {
        self.path = path
        self.serial = serial
        self.onEvent = onEvent
    }

    public func start() {
        let thread = Thread { [self] in run() }
        thread.name = "Baryon Sweeper service"
        thread.qualityOfService = .userInteractive
        self.thread = thread
        thread.start()
    }

    public func stop() {
        stopRequested.withLock { $0 = true }
    }

    private var stopping: Bool { stopRequested.withLock { $0 } }

    private func log(_ kind: LogKind, _ text: String) { onEvent(.log(kind, text)) }

    private func run() {
        var port: SerialPort?
        var failure: String?
        defer {
            port?.close()
            log(failure == nil ? .info : .error, failure ?? "Service stopped, serial port closed.")
            onEvent(.state(.stopped(error: failure)))
        }

        do {
            onEvent(.state(.checkingAdapter))
            port = try SerialPort(path: path)
            switch try port!.echoTest() {
            case .ok:
                log(.success, "Adapter echo OK.")
            case .silent:
                failure = "No echo from the adapter. TX and RX must both connect to the diode, and the diode's stripe (cathode) faces TX."
                return
            case .garbled(let bytes):
                failure = "The adapter's echo was garbled (\(bytes.count) bytes). Check the diode and loose wires, and that nothing else is connected to TX or RX."
                return
            }
            log(.info, "Service started. Using serial \(Self.hex(serial)).")
            try serve(&port)
        } catch let error as SweeperError {
            failure = error.description
        } catch {
            failure = "\(error)"
        }
    }

    private func serve(_ port: inout SerialPort?) throws {
        var bus = BatteryBus(serial: serial)
        var state = State.waitingForPSP
        var warnedAboutNoise = false
        var warnedAboutLowLine = false
        func set(_ new: State) {
            if new != state { state = new; onEvent(.state(new)) }
        }
        onEvent(.state(state))

        // One disconnect episode lasts until the adapter has stayed connected for two seconds or
        // delivered data. A USB adapter that browns out can flap several times in a row.
        var lostSince: Date?
        var reopenedAt = Date.distantPast

        while !stopping {
            let received: [UInt8]
            let send: [UInt8]
            let events: [BatteryBus.Event]
            do {
                received = try port!.read(timeout: 50)
                if !received.isEmpty {
                    (send, events) = bus.receive(received)
                } else if bus.hasPartialPacket {
                    (send, events) = bus.lineIdle()
                } else {
                    if lostSince != nil, Date().timeIntervalSince(reopenedAt) > 2 { lostSince = nil }
                    continue
                }
                if !send.isEmpty { try port!.write(send) }
            } catch is SerialPort.Disconnected {
                port?.close()
                port = nil
                if lostSince == nil {
                    lostSince = Date()
                    set(.reconnecting)
                    log(.warning, "The adapter disconnected. If this keeps happening, power the PSP from the 4.2 V supply and its charger so the adapter does not have to power it.")
                }
                guard let back = waitForPort(until: lostSince!.addingTimeInterval(reconnectTimeout)) else {
                    if stopping { return }
                    throw SweeperError("The adapter stayed disconnected for \(String(format: "%g", reconnectTimeout)) seconds, so the service stopped.")
                }
                port = back
                bus = BatteryBus(serial: serial)
                if state == .reconnecting { log(.info, "The adapter is back.") }
                reopenedAt = Date()
                set(.waitingForPSP)
                continue
            }
            if !received.isEmpty { lostSince = nil }

            for event in events {
                switch event {
                case .request(let packet):
                    if state == .waitingForPSP { set(.talking) }
                    log(.request, Self.describe(packet))
                case .response(let packet):
                    log(.response, Self.describe(packet))
                case .noise(let bytes):
                    log(.noise, "Noise: " + Self.hex(bytes, separator: " "))
                    // A line pulled to 0 V reads as 00 bytes. Seen on a PSP-3000 powered only by its
                    // charger: it held the data line low until 4.2 V was also on the + contact.
                    if bytes.allSatisfy({ $0 == 0 }) {
                        if !warnedAboutLowLine {
                            warnedAboutLowLine = true
                            log(.warning, Self.lowLineAdvice)
                        }
                    } else if !warnedAboutNoise {
                        warnedAboutNoise = true
                        log(.warning, "Received bytes that are not battery packets. If the PSP does not start, check the ground (−) and data contacts.")
                    }
                case .note(let note):
                    if case .authenticated(let key) = note { set(.authenticated(key: key)) }
                    let (kind, text) = Self.describe(note)
                    log(kind, text)
                }
            }
        }
    }

    private func waitForPort(until deadline: Date) -> SerialPort? {
        while !stopping, Date() < deadline {
            Thread.sleep(forTimeInterval: 0.25)
            if access(path, F_OK) == 0, let port = try? SerialPort(path: path) { return port }
        }
        return nil
    }

    static let lowLineAdvice = "The data line is held at 0 V, so the PSP cannot talk. Put 4.2 V on the battery + contact "
        + "(bench supply or charged Li-ion) as well as plugging in the charger, and check the 10 kΩ resistor from 3V3 to RX."

    static func hex<C: Collection>(_ bytes: C, separator: String = "") -> String where C.Element == UInt8 {
        bytes.map { String(format: "%02X", $0) }.joined(separator: separator)
    }

    static func describe(_ packet: BatteryPacket) -> String {
        let bytes = hex(packet.bytes, separator: " ")
        if packet.isRequest {
            let name = BatteryEmulator.describe(command: packet.code).map { "  (\($0))" } ?? ""
            return "PSP →  \(bytes)\(name)"
        }
        return "     ← \(bytes)"
    }

    static func describe(_ note: BatteryEmulator.Note) -> (LogKind, String) {
        func key(_ id: UInt8) -> String { String(format: "0x%02X", id) }
        switch note {
        case .serialSent(let serial):
            return (.info, "Sent battery serial \(hex(serial)).")
        case .authenticationStarted(let id):
            return (.info, "PSP started battery authentication with key \(key(id)).")
        case .authenticated(let id):
            return (.success, "Battery authenticated (key \(key(id))).")
        case .unsupportedKey(let id):
            return (.warning, "No key for \(key(id)): this PSP may be unsupported. Answering with placeholders.")
        case .authenticationOutOfOrder:
            return (.warning, "Authentication step 2 arrived before step 1. Answering with placeholders.")
        case .goHandshake:
            return (.success, "PSPgo handshake request is valid; answered.")
        case .invalidGoHandshake:
            return (.error, "Invalid PSPgo handshake request from syscon; not answered.")
        case .unknownCommand(let command):
            return (.warning, "Unknown command \(key(command)); not answered.")
        case .malformed(let command):
            return (.warning, "Command \(key(command)) was too short; not answered.")
        }
    }
}
