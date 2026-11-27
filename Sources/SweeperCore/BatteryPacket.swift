import Foundation

/// One packet on the PSP battery's one-wire UART (19200 baud, 8E2). Syscon sends
/// `5A len command data… sum`. The battery answers `A5 len 06 data… sum`. `len` counts the bytes
/// after itself, and `sum` is the complement of the low byte of the sum of all bytes before it.
public struct BatteryPacket: Equatable, Sendable {
    public static let requestHeader: UInt8 = 0x5A
    public static let responseHeader: UInt8 = 0xA5
    public static let responseStatus: UInt8 = 0x06

    public let header: UInt8
    /// The command of a request, or the status (06) of a response.
    public let code: UInt8
    public let data: [UInt8]

    public init(header: UInt8, code: UInt8, data: [UInt8] = []) {
        self.header = header
        self.code = code
        self.data = data
    }

    public static func request(_ command: UInt8, _ data: [UInt8] = []) -> BatteryPacket {
        BatteryPacket(header: requestHeader, code: command, data: data)
    }

    public static func response(_ data: [UInt8]) -> BatteryPacket {
        BatteryPacket(header: responseHeader, code: responseStatus, data: data)
    }

    public var isRequest: Bool { header == Self.requestHeader }

    public var bytes: [UInt8] {
        var out = [header, UInt8(data.count + 2), code] + data
        out.append(Self.checksum(out))
        return out
    }

    public static func checksum<C: Collection>(_ bytes: C) -> UInt8 where C.Element == UInt8 {
        ~bytes.reduce(0, &+)
    }
}

/// Splits the bytes from the adapter into packets. On a one-wire bus the stream holds both the
/// PSP's requests and the echo of every reply we send. The parser skips bytes that cannot start a
/// packet and packets whose checksum fails, then resumes at the next 5A or A5 byte.
public struct PacketParser {
    public enum Item: Equatable {
        case packet(BatteryPacket)
        case noise([UInt8])
    }

    private var buffer: [UInt8] = []

    public init() {}

    public var hasPartialPacket: Bool { !buffer.isEmpty }

    public mutating func feed<S: Sequence>(_ bytes: S) -> [Item] where S.Element == UInt8 {
        buffer.append(contentsOf: bytes)
        var items: [Item] = []
        var noise: [UInt8] = []
        func flushNoise() {
            if !noise.isEmpty { items.append(.noise(noise)); noise = [] }
        }

        while let first = buffer.first {
            guard first == BatteryPacket.requestHeader || first == BatteryPacket.responseHeader else {
                noise.append(buffer.removeFirst())
                continue
            }
            guard buffer.count >= 2 else { break }
            let length = Int(buffer[1])
            guard length >= 2 else {
                noise.append(buffer.removeFirst())
                continue
            }
            let total = 2 + length
            guard buffer.count >= total else { break }
            guard BatteryPacket.checksum(buffer[0..<total - 1]) == buffer[total - 1] else {
                noise.append(buffer.removeFirst())
                continue
            }
            flushNoise()
            items.append(.packet(BatteryPacket(header: first, code: buffer[2], data: Array(buffer[3..<total - 1]))))
            buffer.removeFirst(total)
        }
        flushNoise()
        return items
    }

    /// Call when the line has gone quiet: a packet that started but never finished was noise.
    public mutating func dropStalledPacket() -> [Item] {
        guard !buffer.isEmpty else { return [] }
        let first = buffer.removeFirst()
        var items: [Item] = [.noise([first])]
        for item in feed([]) {
            if case .noise(let bytes) = item, case .noise(let previous) = items.last! {
                items[items.count - 1] = .noise(previous + bytes)
            } else {
                items.append(item)
            }
        }
        return items
    }
}
