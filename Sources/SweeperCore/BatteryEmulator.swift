import CommonCrypto
import Foundation

/// The battery serial number reported to syscon. A JigKick service battery reports FFFFFFFF,
/// which makes the PSP boot from the Memory Stick in service mode.
public enum BatteryMode: Hashable, Sendable {
    case service
    case autoboot
    case normal
    /// Eight hex digits, typed the same way as pysweeper's "Custom S/N" field.
    case custom(String)

    public var serialText: String {
        switch self {
        case .service: "FFFFFFFF"
        case .autoboot: "00000000"
        case .normal: "34127856"
        case .custom(let text): text.uppercased()
        }
    }

    /// The bytes sent in reply to command 0C. Like pysweeper, this swaps each pair of bytes of the
    /// typed serial, so "34127856" is sent as 12 34 56 78.
    public func serialBytes() throws -> [UInt8] {
        let text = serialText
        guard text.count == 8 else { throw SweeperError("The serial must be 8 hex digits long.") }
        var bytes: [UInt8] = []
        var index = text.startIndex
        while index < text.endIndex {
            let next = text.index(index, offsetBy: 2)
            guard let byte = UInt8(text[index..<next], radix: 16) else {
                throw SweeperError("The serial can only contain hex digits (0-9, A-F).")
            }
            bytes.append(byte)
            index = next
        }
        return [bytes[1], bytes[0], bytes[3], bytes[2]]
    }
}

public struct SweeperError: Error, CustomStringConvertible, Equatable {
    public let description: String
    public init(_ description: String) { self.description = description }
}

/// Answers syscon's battery requests the way pysweeper (Baryon Sweeper) does, including the
/// battery authentication handshake ("PSP v4 Syscon Handshake Calculator" by Proxima) and the
/// PSPgo handshake.
public struct BatteryEmulator {
    public enum Note: Equatable, Sendable {
        case serialSent([UInt8])
        case authenticationStarted(key: UInt8)
        case authenticated(key: UInt8)
        case unsupportedKey(UInt8)
        case authenticationOutOfOrder
        case goHandshake
        case invalidGoHandshake
        case unknownCommand(UInt8)
        case malformed(UInt8)
    }

    public struct Reply: Equatable {
        public var bytes: [UInt8] = []
        public var notes: [Note] = []
    }

    public let serial: [UInt8]
    private var keyID: UInt8?
    private var challenge1b: [UInt8]?

    public init(serial: [UInt8]) {
        self.serial = serial
    }

    public static func describe(command: UInt8) -> String? {
        switch command {
        case 0x0C: "serial number"
        case 0x16: "manufacturer"
        case 0x80: "authentication step 1"
        case 0x81: "authentication step 2"
        case 0x90: "PSPgo handshake"
        default: nil
        }
    }

    public mutating func handle(_ request: BatteryPacket) -> Reply {
        var reply = Reply()
        func send(_ data: [UInt8]) { reply.bytes += BatteryPacket.response(data).bytes }
        let data = request.data

        switch request.code {
        case 0x0C:
            send(serial)
            reply.notes.append(.serialSent(serial))

        case 0x80:
            guard data.count >= 9 else { reply.notes.append(.malformed(request.code)); break }
            let id = data[0]
            keyID = id
            guard let key = Self.keys[id], let secret = Self.challenge1Secrets[id], Self.challenge2Secrets[id] != nil else {
                challenge1b = nil
                send(Self.placeholder)
                reply.notes.append(.unsupportedKey(id))
                break
            }
            let a = AES128.encrypt(key, secret + data[1..<9])
            let b = Self.transpose(AES128.encrypt(key, a))
            challenge1b = Array(b[0..<8])
            send(Array(a[0..<8] + b[0..<8]))
            reply.notes.append(.authenticationStarted(key: id))

        case 0x81:
            guard let id = keyID, let key = Self.keys[id], let secret = Self.challenge2Secrets[id], let previous = challenge1b else {
                send(Self.placeholder)
                reply.notes.append(keyID.map { .unsupportedKey($0) } ?? .authenticationOutOfOrder)
                break
            }
            send(AES128.encrypt(key, AES128.encrypt(key, previous + secret)))
            reply.notes.append(.authenticated(key: id))
            if id == 0xEB || id == 0xB3 {
                // pysweeper puts this request on the bus after step 2 for these keys. Its echo then
                // reaches us as a request and is answered like any other.
                reply.bytes += BatteryPacket.request(0x01).bytes
            }

        case 0x90:
            guard data.count >= 0x28 else { reply.notes.append(.malformed(request.code)); break }
            let payload = AES128.decryptCBC(Self.goKey1, Array(data[0x08..<0x28]))
            guard Array(payload[0x10..<0x20]) == Self.goSecret else {
                reply.notes.append(.invalidGoHandshake)
                break
            }
            let response = AES128.decryptCBC(Self.goKey2, Array(payload[8..<16] + payload[0..<8]) + [UInt8](repeating: 0, count: 16))
            send([0x20, 0x01, 0x00, 0x00, 0x82, 0x82, 0x82, 0x82] + response)
            reply.notes.append(.goHandshake)

        default:
            if let fixed = Self.fixedReplies[request.code] {
                send(fixed)
            } else {
                reply.notes.append(.unknownCommand(request.code))
            }
        }
        return reply
    }

    /// pysweeper answers with placeholders when it has no key for the PSP's syscon.
    static let placeholder = [UInt8](repeating: 0xFF, count: 16)

    /// Replies to the status commands, copied from pysweeper.
    static let fixedReplies: [UInt8: [UInt8]] = [
        0x01: [0x10, 0xC3, 0x06],
        0x02: [0x1B],
        0x03: [0x36, 0x10],
        0x04: [0x68, 0x10],
        0x07: [0x08, 0x07],
        0x08: [0xE2, 0x04],
        0x09: [0x01, 0x04],
        0x0B: [0x0F, 0x00],
        0x0D: [0x9D, 0x10, 0x10, 0x28, 0x14],
        0x16: Array("SonyEnergyDevices".utf8),
    ]

    /// Transposes a 4×4 byte matrix (pysweeper's MatrixSwap).
    static func transpose(_ block: [UInt8]) -> [UInt8] {
        (0..<16).map { block[($0 % 4) * 4 + $0 / 4] }
    }

    static let keys = hexTable([
        0x00: "5C52D91CF382ACA489D88178EC16297B",
        0x01: "9D4F50FCE1B68E1209307DDBA6A5B5AA",
        0x02: "0975988864ACF7621BC0909DF0FCABFF",
        0x03: "C9115CE2064A2686D8D6D9D08CDE3059",
        0x04: "667539D2FB4273B2903FD7A39ED2C60C",
        0x05: "F4FAEF20F4DBAB31D18674FD8F990566",
        0x06: "EA0C811363D7E930F961135A4F352DDC",
        0x08: "0A2E73305C382D4F310D0AED84A41800",
        0x09: "D20474308FE269046ED7BB07CF1CFF43",
        0x0A: "AC00C0E3E80AF0683FDD1745194543BD",
        0x0B: "0177D750BDFD2BC1A0493A134A4C6ACF",
        0x0C: "05349170939345EE951A14843334A0DE",
        0x0D: "DFF3FCD608B05597CF09A23BD17D3FD2",
        0x2F: "4AA7C7B01134466FAC82163E4BB51BF9",
        0x97: "CAC8B87ACD9EC49690ABE0813920B110",
        0xB3: "03BEB65499140483BA187A64EF90261D",
        0xD9: "C7AC1306DEFE39EC83A1483B0EE2EC89",
        0xEB: "418499BE9D35A3B9FC6AD0D6F041BB26",
    ])

    static let challenge1Secrets = hexTable([
        0x00: "D2072253A4F27468", 0x01: "B37A16EF557BD089", 0x02: "A04E32BBA7139E46",
        0x03: "B0B809833989FAE2", 0x04: "FE7D7899BFEC47C5", 0x05: "306F3A03D86CBEE4",
        0x06: "8422DFEAE21B63C2", 0x08: "AD4043B256EB458B", 0x0A: "C2377E8A74096C5F",
        0x0D: "581C7F1944F96262", 0x2F: "F1BC562BD55BB077", 0x97: "AF6010A846F741F3",
        0xB3: "DBD3AEA4DB046410", 0xD9: "90E1F0C00178E3FF", 0xEB: "0BD9027E851FA123",
    ])

    static let challenge2Secrets = hexTable([
        0x00: "F5D7D4B575F08E4E", 0x01: "CC699581FD89126C", 0x02: "495E034794931D7B",
        0x03: "F4E04313AD2EB4DB", 0x04: "865E3EEF9DFBB1FD", 0x05: "FF72BD2B83B89D2F",
        0x06: "58B95AAEF399DBD0", 0x08: "67C07215D96B39A1", 0x0A: "093EC519AF0F502D",
        0x0D: "318053875C203E24", 0x2F: "1BDF2433EB29155B", 0x97: "9DEEC01144B66F41",
        0xB3: "E32B8F56B2641298", 0xD9: "C34A6A7B205FE8F9", 0xEB: "F791ED0B3F49A448",
    ])

    static let goKey1 = hex("C66E9ED6ECBCB121B7465D25037D6646")
    static let goKey2 = hex("DA24DAB43A61CBDF61FD255D0AEA7957")
    static let goSecret = hex("880E2A94110926B20E53E22AE648AE9D")

    static func hex(_ text: String) -> [UInt8] {
        stride(from: 0, to: text.count, by: 2).map {
            let start = text.index(text.startIndex, offsetBy: $0)
            return UInt8(text[start..<text.index(start, offsetBy: 2)], radix: 16)!
        }
    }

    static func hexTable(_ table: [UInt8: String]) -> [UInt8: [UInt8]] {
        table.mapValues(hex)
    }
}

/// AES-128 without padding, through CommonCrypto.
enum AES128 {
    static func encrypt<C: Collection>(_ key: [UInt8], _ block: C) -> [UInt8] where C.Element == UInt8 {
        crypt(CCOperation(kCCEncrypt), CCOptions(kCCOptionECBMode), key, Array(block))
    }

    /// CBC with a zero IV.
    static func decryptCBC(_ key: [UInt8], _ data: [UInt8]) -> [UInt8] {
        crypt(CCOperation(kCCDecrypt), 0, key, data)
    }

    private static func crypt(_ operation: CCOperation, _ options: CCOptions, _ key: [UInt8], _ input: [UInt8]) -> [UInt8] {
        precondition(key.count == kCCKeySizeAES128 && input.count % kCCBlockSizeAES128 == 0)
        var output = [UInt8](repeating: 0, count: input.count)
        var moved = 0
        let iv = [UInt8](repeating: 0, count: kCCBlockSizeAES128)
        let status = CCCrypt(operation, CCAlgorithm(kCCAlgorithmAES), options, key, key.count, iv,
                             input, input.count, &output, output.count, &moved)
        precondition(status == kCCSuccess && moved == input.count, "CCCrypt failed: \(status)")
        return output
    }
}
