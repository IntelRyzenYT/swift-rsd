// direct port of https://github.com/jkcoxson/idevice/blob/master/idevice/src/remote_pairing/tlv.rs
import Foundation

public enum PairingDataComponentType: UInt8, Sendable {
    case method = 0x0
    case identifier = 0x01
    case salt = 0x02
    case publicKey = 0x03
    case proof = 0x04
    case encryptedData = 0x05
    case state = 0x06
    case errorResponse = 0x07
    case retryDelay = 0x08
    case certificate = 0x09
    case signature = 0x0a
    case permissions = 0x0b
    case fragmentData = 0x0c
    case fragmentLast = 0x0d
    case sessionID = 0x0e
    case ttl = 0x0f
    case extraData = 0x10
    case info = 0x11
    case acl = 0x12
    case flags = 0x13
    case validationData = 0x14
    case mfiAuthToken = 0x15
    case mfiProductType = 0x16
    case serialNumber = 0x17
    case mfiAuthTokenUUID = 0x18
    case appFlags = 0x19
    case ownershipProof = 0x1a
    case setupCodeType = 0x1b
    case productionData = 0x1c
    case appInfo = 0x1d
    case separator = 0xff
}

public struct TLV8Item: Sendable {
    public init(type: PairingDataComponentType, value: Data) {
        self.type = type
        self.value = value
    }
    public let type: PairingDataComponentType
    public let value: Data
}

public struct TLV8 {
    public enum TLV8Error: Error {
        case malformedTLV
        case unknownTLV(_ unknown: UInt8)
    }
    public static func serialize(items: [TLV8Item]) -> Data {
        var ret = Data()
        for item in items {
            var remaining = item.value[...]
            repeat {
                let chunk = remaining.prefix(255)
                ret.append(item.type.rawValue)
                ret.append(UInt8(chunk.count))
                ret.append(contentsOf: chunk)
                remaining = remaining.dropFirst(chunk.count)
            } while !remaining.isEmpty
        }
        return ret
    }

    public static func deserialize(input: Data) throws(TLV8Error) -> [TLV8Item] {
        var idx = 0
        var result = [TLV8Item]()

        while idx + 2 <= input.count {
            let typeByte = input[idx]
            let length = Int(input[idx + 1])
            idx += 2

            if idx + length > input.count {
                throw TLV8Error.malformedTLV
            }

            let data = Data(input[idx..<idx + length])
            idx += length

            guard let type = PairingDataComponentType(rawValue: typeByte) else {
                throw TLV8Error.unknownTLV(typeByte)
            }

            result.append(TLV8Item(type: type, value: data))
        }

        return result
    }

    public static func collect(_ type: PairingDataComponentType, from items: [TLV8Item]) -> Data? {
        let values = items.filter { $0.type == type }.map(\.value)
        return values.isEmpty ? nil : values.reduce(Data(), +)
    }
}
