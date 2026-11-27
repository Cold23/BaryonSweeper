import Foundation
import Testing
@testable import SweeperCore

func bytes(_ hex: String) -> [UInt8] { BatteryEmulator.hex(hex.replacingOccurrences(of: " ", with: "")) }

/// A one-wire bus: whatever the emulator sends comes back to it, as through the adapter's diode.
/// Returns every byte the emulator sent in answer to `request`.
func exchange(_ bus: inout BatteryBus, _ request: [UInt8]) -> [UInt8] {
    var sent: [UInt8] = []
    var (send, _) = bus.receive(request)
    while !send.isEmpty {
        sent += send
        (send, _) = bus.receive(send)
    }
    #expect(!bus.hasPartialPacket)
    return sent
}

@Suite struct EmulatorTests {
    /// Captured from pysweeper 1808f3d (khubik2/pysweeper) running unmodified against a simulated
    /// one-wire bus: each syscon request, then every byte pysweeper wrote in reply.
    static let pysweeperService: [(String, String)] = [
        ("5A0201A2", "A5050610C30676"),
        ("5A0202A1", "A503061B36"),
        ("5A0203A0", "A5040636100A"),
        ("5A02049F", "A504066810D8"),
        ("5A02079C", "A50406080741"),
        ("5A02089B", "A50406E2046A"),
        ("5A02099A", "A5040601044B"),
        ("5A020B98", "A504060F0041"),
        ("5A020C97", "A50606FFFFFFFF52"),
        ("5A020D96", "A507069D1010281454"),
        ("5A02168D", "A51306536F6E79456E65726779446576696365736B"),
        ("5A0B80D90123456789ABCDEF81", "A51206289B7D86D851A49BD3249B60AA436CE6E3"),
        ("5A028122", "A512064C7FC1374FA735ACBB0E8ABCB6FD9B4605"),
        ("5A0B80000123456789ABCDEF5A", "A512066FCCFA09F0B116B8BF335D84ED3D34ABB9"),
        ("5A028122", "A512062FB9FD95B5DE4C7161AADAF422E3FF8813"),
        ("5A0B802F0123456789ABCDEF2B", "A51206C4D36B83E987906C82FE2E91EAD4E8A1CB"),
        ("5A028122", "A512062560D44B69371E217723DE654518217DE7"),
        ("5A0B80EB0123456789ABCDEF6F", "A512063AD7A8460934F450C331A18B7739DF0310"),
        ("5A028122", "A51206C2935CE5EF239259B245C8749A0D5C4F2A5A0201A2A5050610C30676"),
        ("5A0B80B30123456789ABCDEFA7", "A51206CA3CF2FB3772C1DAEDA17E271052FC1961"),
        ("5A028122", "A512067C15992F39E2DC1E6B88A96F4496D485965A0201A2A5050610C30676"),
        ("5A2A901122334455667788418BB40F71C32649D94E7CA22C7DE998341DC81AE01C7E37ACA4A69EF56CE1D755",
         "A52A062001000082828282EE31E768263FD6E059A5993961382134456717DA2E0578CD28DC827CCA03341A88"),
    ]

    @Test func repliesMatchPysweeperByteForByte() throws {
        var bus = BatteryBus(serial: try BatteryMode.service.serialBytes())
        for (request, expected) in Self.pysweeperService {
            #expect(exchange(&bus, bytes(request)) == bytes(expected), "request \(request)")
        }
    }

    @Test(arguments: [(BatteryMode.normal, "A50606123456783A"), (.custom("a1b2c3d4"), "A50606B2A1D4C364"),
                      (.autoboot, "A50606000000004E")])
    func serialFollowsMode(mode: BatteryMode, expected: String) throws {
        var bus = BatteryBus(serial: try mode.serialBytes())
        #expect(exchange(&bus, bytes("5A020C97")) == bytes(expected))
    }

    @Test func customSerialIsValidated() {
        #expect(throws: SweeperError("The serial must be 8 hex digits long.")) { try BatteryMode.custom("FFFF").serialBytes() }
        #expect(throws: SweeperError("The serial can only contain hex digits (0-9, A-F).")) {
            try BatteryMode.custom("FFFFFFFG").serialBytes()
        }
    }

    @Test func authenticationReportsTheKey() {
        var emulator = BatteryEmulator(serial: [0xFF, 0xFF, 0xFF, 0xFF])
        #expect(emulator.handle(.request(0x80, bytes("D90123456789ABCDEF"))).notes == [.authenticationStarted(key: 0xD9)])
        #expect(emulator.handle(.request(0x81)).notes == [.authenticated(key: 0xD9)])
    }

    @Test(arguments: [UInt8(0x07), 0x09, 0x0B, 0x0C, 0x42])
    func unknownKeysGetWellFormedPlaceholders(key: UInt8) {
        var emulator = BatteryEmulator(serial: [0, 0, 0, 0])
        let placeholder = BatteryPacket.response([UInt8](repeating: 0xFF, count: 16)).bytes
        let step1 = emulator.handle(.request(0x80, [key] + bytes("0123456789ABCDEF")))
        #expect(step1 == .init(bytes: placeholder, notes: [.unsupportedKey(key)]))
        let step2 = emulator.handle(.request(0x81))
        #expect(step2 == .init(bytes: placeholder, notes: [.unsupportedKey(key)]))
    }

    @Test func stepTwoBeforeStepOneIsAnsweredWithPlaceholders() {
        var emulator = BatteryEmulator(serial: [0, 0, 0, 0])
        #expect(emulator.handle(.request(0x81)).notes == [.authenticationOutOfOrder])
    }

    @Test func unknownShortAndForgedRequestsAreNotAnswered() {
        var emulator = BatteryEmulator(serial: [0, 0, 0, 0])
        #expect(emulator.handle(.request(0x55)) == .init(notes: [.unknownCommand(0x55)]))
        #expect(emulator.handle(.request(0x80, [0xD9, 1, 2])) == .init(notes: [.malformed(0x80)]))
        #expect(emulator.handle(.request(0x90, [UInt8](repeating: 0, count: 0x28))) == .init(notes: [.invalidGoHandshake]))
    }
}

@Suite struct PacketParserTests {
    @Test func checksumIsTheComplementOfTheByteSum() {
        #expect(BatteryPacket.request(0x01).bytes == bytes("5A0201A2"))
        #expect(BatteryPacket.response([0x1B]).bytes == bytes("A503061B36"))
    }

    @Test func splitsPacketsAcrossReads() {
        var parser = PacketParser()
        #expect(parser.feed(bytes("5A02")).isEmpty)
        #expect(parser.hasPartialPacket)
        #expect(parser.feed(bytes("0C97A503")) == [.packet(.request(0x0C))])
        #expect(parser.feed(bytes("061B365A0201A2")) == [.packet(.response([0x1B])), .packet(.request(0x01))])
        #expect(!parser.hasPartialPacket)
    }

    @Test func skipsNoiseAndResynchronises() {
        var parser = PacketParser()
        // Line noise, then a 5A whose checksum fails, then a real request.
        #expect(parser.feed(bytes("00FF5A02FF005A020C97")) == [.noise(bytes("00FF5A02FF00")), .packet(.request(0x0C))])
    }

    @Test func dropsAPacketThatNeverFinishes() {
        var parser = PacketParser()
        #expect(parser.feed(bytes("5AFF0C")).isEmpty)
        #expect(parser.dropStalledPacket() == [.noise(bytes("5AFF0C"))])
        #expect(parser.feed(bytes("5A020C97")) == [.packet(.request(0x0C))])
    }
}

@Suite struct SerialPortListTests {
    @Test func findsBuiltInPortsThroughIOKit() throws {
        let builtIn = try FileManager.default.contentsOfDirectory(atPath: "/dev").filter { $0.hasPrefix("cu.") }.map { "/dev/" + $0 }
        let found = SerialPorts.all()
        #expect(Set(found.map(\.path)) == Set(builtIn))
        #expect(SerialPorts.usbAdapters().allSatisfy { $0.isUSB })
    }

    @Test func namesTheAdapterChip() {
        #expect(SerialPortInfo(path: "/dev/cu.usbserial-1410", usbProduct: "USB Serial", usbVendorID: 0x1A86).title == "CH340 – cu.usbserial-1410")
        #expect(SerialPortInfo(path: "/dev/cu.usbmodem1", usbProduct: "Thing ", usbVendorID: 0x1234).title == "Thing – cu.usbmodem1")
    }
}
