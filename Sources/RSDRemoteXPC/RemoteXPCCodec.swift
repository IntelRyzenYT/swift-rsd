// Copyright (c) 2026 IntelRyzen
// SPDX-License-Identifier: MPL-2.0

@_spi(Package) import RSDShared
import Foundation

@_spi(Package) public struct RemoteXPCCodec {
    private enum XPCObjectType: UInt32 {
        case null = 0x00001000
        case bool = 0x00002000
        case int64 = 0x00003000
        case uint64 = 0x00004000
        case double = 0x00005000
        case date = 0x00007000
        case data = 0x00008000
        case string = 0x00009000
        case uuid = 0x0000A000
        case array = 0x0000E000
        case dictionary = 0x0000F000
    }

    private static let wrapperHeaderLength = 24

    @_spi(Package) public static func encodeMessage(
        _ value: RemoteXPCValue?,
        flags: RemoteXPCFlags = [.alwaysSet],
        messageID: UInt64
    ) -> Data {
        let body = value.map(encodeObjectRoot) ?? Data()
        var frame = Data()
        frame.appendLE(RSDConstants.xpcMessageMagic)
        frame.appendLE(flags.rawValue)
        frame.appendLE(UInt64(body.count))
        frame.appendLE(messageID)
        frame.append(body)
        return frame
    }

    @_spi(Package) public static func encodeObjectRoot(_ value: RemoteXPCValue) -> Data {
        var data = Data()
        data.appendLE(RSDConstants.xpcObjectMagic)
        data.appendLE(RSDConstants.xpcProtocolVersion)
        encodeValue(value, into: &data)
        return data
    }

    private static func encodeValue(_ value: RemoteXPCValue, into data: inout Data) {
        switch value {
        case .null:
            data.appendLE(XPCObjectType.null.rawValue)

        case .bool(let value):
            data.appendLE(XPCObjectType.bool.rawValue)
            data.appendLE(UInt32(value ? 1 : 0))

        case .int64(let value):
            data.appendLE(XPCObjectType.int64.rawValue)
            data.appendLE(value)

        case .uint64(let value):
            data.appendLE(XPCObjectType.uint64.rawValue)
            data.appendLE(value)

        case .double(let value):
            data.appendLE(XPCObjectType.double.rawValue)
            data.appendLE(value.bitPattern)

        case .date(let value):
            data.appendLE(XPCObjectType.date.rawValue)
            let nanoseconds = Int64(value.timeIntervalSince1970 * 1_000_000_000)
            data.appendLE(nanoseconds)

        case .data(let value):
            data.appendLE(XPCObjectType.data.rawValue)
            data.appendLE(UInt32(value.count))
            data.append(value)
            data.padTo4Bytes()

        case .string(let value):
            data.appendLE(XPCObjectType.string.rawValue)
            var utf8 = Data(value.utf8)
            utf8.append(0)
            data.appendLE(UInt32(utf8.count))
            data.append(utf8)
            data.padTo4Bytes()

        case .uuid(let value):
            data.appendLE(XPCObjectType.uuid.rawValue)
            withUnsafeBytes(of: value) { data.append(contentsOf: $0) }

        case .array(let values):
            var contents = Data()
            contents.appendLE(UInt32(values.count))
            for value in values {
                encodeValue(value, into: &contents)
            }
            data.appendLE(XPCObjectType.array.rawValue)
            data.appendLE(UInt32(contents.count))
            data.append(contents)

        case .dictionary(let values):
            var contents = Data()
            contents.appendLE(UInt32(values.count))
            for (key, value) in values {
                var keyBytes = Data(key.utf8)
                keyBytes.append(0)
                contents.append(keyBytes)
                contents.padTo4Bytes()
                encodeValue(value, into: &contents)
            }
            data.appendLE(XPCObjectType.dictionary.rawValue)
            data.appendLE(UInt32(contents.count))
            data.append(contents)
        }
    }

    @_spi(Package) public static func decodeMessage(
        _ data: Data
    ) throws -> (flags: RemoteXPCFlags, messageID: UInt64, body: RemoteXPCValue?) {
        var cursor = 0
        let magic: UInt32 = try data.readLE(at: &cursor)
        guard magic == RSDConstants.xpcMessageMagic else {
            throw invalidMessage()
        }
        let rawFlags: UInt32 = try data.readLE(at: &cursor)
        let bodyLength: UInt64 = try data.readLE(at: &cursor)
        let messageID: UInt64 = try data.readLE(at: &cursor)
        guard bodyLength <= UInt64(data.count - cursor) else {
            throw invalidMessage()
        }

        guard bodyLength > 0 else {
            return (RemoteXPCFlags(rawValue: rawFlags), messageID, nil)
        }

        let body = data.subdata(in: cursor..<(cursor + Int(bodyLength)))
        return (
            RemoteXPCFlags(rawValue: rawFlags),
            messageID,
            try decodeObjectRoot(body)
        )
    }

    @_spi(Package) public static func decodeMessages(
        from data: inout Data
    ) throws -> [(flags: RemoteXPCFlags, messageID: UInt64, body: RemoteXPCValue?)] {
        var messages: [(flags: RemoteXPCFlags, messageID: UInt64, body: RemoteXPCValue?)] = []
        while let length = try messageLength(in: data), data.count >= length {
            messages.append(try decodeMessage(Data(data.prefix(length))))
            data = Data(data.dropFirst(length))
        }
        return messages
    }

    private static func messageLength(in data: Data) throws -> Int? {
        guard data.count >= wrapperHeaderLength else { return nil }

        var cursor = 0
        let magic: UInt32 = try data.readLE(at: &cursor)
        guard magic == RSDConstants.xpcMessageMagic else {
            throw invalidMessage()
        }
        _ = try data.readLE(at: &cursor) as UInt32
        let bodyLength: UInt64 = try data.readLE(at: &cursor)
        guard bodyLength <= UInt64(Int.max - wrapperHeaderLength) else {
            throw invalidMessage()
        }
        return wrapperHeaderLength + Int(bodyLength)
    }

    @_spi(Package) public static func decodeObjectRoot(_ data: Data) throws -> RemoteXPCValue {
        var cursor = 0
        let magic: UInt32 = try data.readLE(at: &cursor)
        guard magic == RSDConstants.xpcObjectMagic else {
            throw invalidMessage()
        }
        let version: UInt32 = try data.readLE(at: &cursor)
        guard version == RSDConstants.xpcProtocolVersion else {
            throw invalidMessage()
        }
        return try decodeValue(from: data, cursor: &cursor, limit: data.count)
    }

    private static func decodeValue(
        from data: Data,
        cursor: inout Int,
        limit: Int
    ) throws -> RemoteXPCValue {
        let rawType: UInt32 = try readLE(from: data, cursor: &cursor, limit: limit)
        guard let type = XPCObjectType(rawValue: rawType) else {
            throw invalidMessage()
        }

        switch type {
        case .null:
            return .null

        case .bool:
            let value: UInt32 = try readLE(from: data, cursor: &cursor, limit: limit)
            return .bool(value & 0xFF != 0)

        case .int64:
            return .int64(try readLE(from: data, cursor: &cursor, limit: limit))

        case .uint64:
            return .uint64(try readLE(from: data, cursor: &cursor, limit: limit))

        case .double:
            let bits: UInt64 = try readLE(from: data, cursor: &cursor, limit: limit)
            return .double(Double(bitPattern: bits))

        case .date:
            let nanoseconds: Int64 = try readLE(from: data, cursor: &cursor, limit: limit)
            return .date(Date(timeIntervalSince1970: Double(nanoseconds) / 1_000_000_000))

        case .data:
            let length = Int(try readLE(from: data, cursor: &cursor, limit: limit) as UInt32)
            let bytes = try readBytes(length, from: data, cursor: &cursor, limit: limit)
            cursor = alignedCursor(cursor)
            guard cursor <= limit else { throw invalidMessage() }
            return .data(bytes)

        case .string:
            let length = Int(try readLE(from: data, cursor: &cursor, limit: limit) as UInt32)
            let bytes = try readBytes(length, from: data, cursor: &cursor, limit: limit)
            cursor = alignedCursor(cursor)
            guard cursor <= limit else { throw invalidMessage() }
            let stringBytes = bytes.last == 0 ? bytes.dropLast() : bytes[...]
            guard let value = String(data: Data(stringBytes), encoding: .utf8) else {
                throw invalidMessage()
            }
            return .string(value)

        case .uuid:
            let bytes = try readBytes(MemoryLayout<uuid_t>.size, from: data, cursor: &cursor, limit: limit)
            let uuid = bytes.withUnsafeBytes { UUID(uuid: $0.loadUnaligned(as: uuid_t.self)) }
            return .uuid(uuid)

        case .array:
            let contentLength = Int(try readLE(from: data, cursor: &cursor, limit: limit) as UInt32)
            let contentEnd = try contentEnd(for: contentLength, cursor: cursor, limit: limit)
            let count = Int(try readLE(from: data, cursor: &cursor, limit: contentEnd) as UInt32)
            var values: [RemoteXPCValue] = []
            values.reserveCapacity(count)
            for _ in 0..<count {
                values.append(try decodeValue(from: data, cursor: &cursor, limit: contentEnd))
            }
            guard cursor == contentEnd else { throw invalidMessage() }
            return .array(values)

        case .dictionary:
            let contentLength = Int(try readLE(from: data, cursor: &cursor, limit: limit) as UInt32)
            let contentEnd = try contentEnd(for: contentLength, cursor: cursor, limit: limit)
            let count = Int(try readLE(from: data, cursor: &cursor, limit: contentEnd) as UInt32)
            var values: [String: RemoteXPCValue] = [:]
            values.reserveCapacity(count)

            for _ in 0..<count {
                guard cursor < contentEnd,
                      let terminator = data[cursor..<contentEnd].firstIndex(of: 0) else {
                    throw invalidMessage()
                }
                let keyData = data.subdata(in: cursor..<terminator)
                guard let key = String(data: keyData, encoding: .utf8) else {
                    throw invalidMessage()
                }
                cursor = alignedCursor(terminator + 1)
                guard cursor <= contentEnd else { throw invalidMessage() }
                values[key] = try decodeValue(from: data, cursor: &cursor, limit: contentEnd)
            }
            guard cursor == contentEnd else { throw invalidMessage() }
            return .dictionary(values)
        }
    }

    private static func readLE<T: FixedWidthInteger>(
        from data: Data,
        cursor: inout Int,
        limit: Int
    ) throws -> T {
        let length = MemoryLayout<T>.size
        guard cursor <= limit, length <= limit - cursor else {
            throw invalidMessage()
        }
        return try data.readLE(at: &cursor)
    }

    private static func readBytes(
        _ length: Int,
        from data: Data,
        cursor: inout Int,
        limit: Int
    ) throws -> Data {
        guard length >= 0, cursor <= limit, length <= limit - cursor else {
            throw invalidMessage()
        }
        return try data.readBytes(count: length, at: &cursor)
    }

    private static func contentEnd(for length: Int, cursor: Int, limit: Int) throws -> Int {
        guard length >= 0, cursor <= limit, length <= limit - cursor else {
            throw invalidMessage()
        }
        return cursor + length
    }

    private static func alignedCursor(_ cursor: Int) -> Int {
        (cursor + 3) & ~3
    }

    private static func invalidMessage() -> NSError {
        NSError(domain: "com.intelryzen.rsd", code: 1)
    }
}
