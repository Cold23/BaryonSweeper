import Foundation

/// The emulator's side of the one-wire bus. It takes the bytes read from the adapter (the PSP's
/// requests plus the echo of our own replies) and returns the bytes to send back.
public struct BatteryBus {
    public enum Event: Equatable {
        /// A request on the bus: from syscon, or the echo of one the emulator sent itself.
        case request(BatteryPacket)
        /// The echo of a reply the emulator sent.
        case response(BatteryPacket)
        case noise([UInt8])
        case note(BatteryEmulator.Note)
    }

    private var parser = PacketParser()
    private var emulator: BatteryEmulator

    public init(serial: [UInt8]) {
        emulator = BatteryEmulator(serial: serial)
    }

    public var hasPartialPacket: Bool { parser.hasPartialPacket }

    public mutating func receive(_ bytes: [UInt8]) -> (send: [UInt8], events: [Event]) {
        process(parser.feed(bytes))
    }

    /// Call when nothing arrived for a while, so a broken packet does not block the parser.
    public mutating func lineIdle() -> (send: [UInt8], events: [Event]) {
        process(parser.dropStalledPacket())
    }

    private mutating func process(_ items: [PacketParser.Item]) -> (send: [UInt8], events: [Event]) {
        var send: [UInt8] = []
        var events: [Event] = []
        for item in items {
            switch item {
            case .noise(let bytes):
                events.append(.noise(bytes))
            case .packet(let packet) where packet.isRequest:
                events.append(.request(packet))
                let reply = emulator.handle(packet)
                send += reply.bytes
                events += reply.notes.map(Event.note)
            case .packet(let packet):
                events.append(.response(packet))
            }
        }
        return (send, events)
    }
}
