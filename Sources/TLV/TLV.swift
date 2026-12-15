// Copyright (c) 2026 IntelRyzen
// SPDX-License-Identifier: MPL-2.0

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
    /// Creates a TLV item with the specified type and value
    ///
    /// - Parameters:
    ///   - type: The TLV component type
    ///   - value: The component's raw bytes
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
    /// Serializes TLV items, splitting values longer than 255 bytes into chunks
    ///
    /// - Parameter items: The TLV items to encode
    /// - Returns: Their TLV8 wire representation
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

    /// Parses TLV8 items from their wire representation
    ///
    /// - Parameter input: The encoded TLV8 bytes
    /// - Returns: The parsed items
    /// - Throws: `TLV8Error.malformedTLV` for truncated data, or
    ///   `TLV8Error.unknownTLV` for an unrecognized component type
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

    /// Concatenates the values of all items matching a component type
    ///
    /// - Parameters:
    ///   - type: The component type to collect
    ///   - items: The items to search
    /// - Returns: The concatenated value, or `nil` if no matching items exist
    public static func collect(_ type: PairingDataComponentType, from items: [TLV8Item]) -> Data? {
        let values = items.filter { $0.type == type }.map(\.value)
        return values.isEmpty ? nil : values.reduce(Data(), +)
    }
}
