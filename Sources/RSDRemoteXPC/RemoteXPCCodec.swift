import RSDShared
import Foundation

package struct RemoteXPCCodec {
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
    
    package static func encodeMessage(_ value: RemoteXPCValue?, flags: RemoteXPCFlags = [.alwaysSet], messageID: UInt64) -> Data {
        let body = value.flatMap { encodeObjectRoot($0) } ?? Data()
        var frame = Data()
        frame.appendLE(RSDConstants.xpcMessageMagic)
        frame.appendLE(flags.rawValue)
        frame.appendLE(UInt64(body.count))
        frame.appendLE(messageID)
        frame.append(body)
        return frame
    }
    
    package static func encodeObjectRoot(_ value: RemoteXPCValue) -> Data {
        var ret = Data()
        ret.appendLE(RSDConstants.xpcObjectMagic)
        ret.appendLE(RSDConstants.xpcProtocolVersion)
        encodeValue(value, into: &ret)
        return ret
    }
    
    private static func encodeValue(_ value: RemoteXPCValue, into ret: inout Data) {
        switch value {
        case .null:
            ret.appendLE(XPCObjectType.null.rawValue)
        case .bool(let bool):
            ret.appendLE(XPCObjectType.bool.rawValue)
            ret.appendLE(UInt32(bool ? 1 : 0))
        case .int64(let num):
            ret.appendLE(XPCObjectType.int64.rawValue)
            ret.appendLE(num)
        case .uint64(let num):
            ret.appendLE(XPCObjectType.uint64.rawValue)
            ret.appendLE(num)
        case .double(let num):
            ret.appendLE(XPCObjectType.double.rawValue)
            ret.appendLE(num.bitPattern)
        case .date(let date):
            ret.appendLE(XPCObjectType.date.rawValue)
            let nanos = Int64(date.timeIntervalSince1970 * 1_000_000_000)
            ret.appendLE(nanos)
        case .data(let data):
            ret.appendLE(XPCObjectType.data.rawValue)
            ret.appendLE(UInt32(data.count))
            ret.append(data)
            ret.padTo4Bytes()
        case .string(let str):
            ret.appendLE(XPCObjectType.string.rawValue)
            var utf8 = Data(str.utf8)
            utf8.append(0x0)
            ret.appendLE(UInt32(utf8.count))
            ret.append(utf8)
            ret.padTo4Bytes()
        case .uuid(let uuid):
            ret.appendLE(XPCObjectType.uuid.rawValue)
            withUnsafeBytes(of: uuid) { ret.append(contentsOf: $0) }
        case .array(let items):
            ret.appendLE(XPCObjectType.array.rawValue)
            ret.appendLE(UInt32(items.count))
            for item in items {
                encodeValue(item, into: &ret)
            }
        case .dictionary(let dict):
            ret.appendLE(XPCObjectType.dictionary.rawValue)
            ret.appendLE(UInt32(dict.count))
            for (key, val) in dict {
                var keyBytes = Data(key.utf8)
                keyBytes.append(0x00)
                ret.append(keyBytes)
                ret.padTo4Bytes()
                encodeValue(val, into: &ret)
            }
        }
    }
    
    package static func decodeMessage(_ data: Data) throws -> (flags: RemoteXPCFlags, messageID: UInt64, body: RemoteXPCValue?) {
        var cursor = 0
        let msgMagic: UInt32 = try data.readLE(at: &cursor)
        guard msgMagic == RSDConstants.xpcMessageMagic else {
            throw NSError(domain: "com.intelryzen.rsd", code: 1)
        }
        let rawFlags: UInt32 = try data.readLE(at: &cursor)
        let bodyLen: UInt64 = try data.readLE(at: &cursor)
        let messageID: UInt64 = try data.readLE(at: &cursor)

        guard cursor + Int(bodyLen) <= data.count else {
            throw NSError(domain: "com.intelryzen.rsd", code: 1)
        }
        if bodyLen == 0 {
            return (RemoteXPCFlags(rawValue: rawFlags), messageID, nil)
        }
        let bodySlice = data.subdata(in: cursor..<(cursor + Int(bodyLen)))
        let decoded = try decodeObjectRoot(bodySlice)
        return (RemoteXPCFlags(rawValue: rawFlags), messageID, decoded)
    }
    
    package static func decodeObjectRoot(_ data: Data) throws -> RemoteXPCValue {
        var cursor = 0
        let objMagic: UInt32 = try data.readLE(at: &cursor)
        guard objMagic == RSDConstants.xpcObjectMagic else {
            throw NSError(domain: "com.intelryzen.rsd", code: 1)
        }
        let version: UInt32 = try data.readLE(at: &cursor)
        guard version == RSDConstants.xpcProtocolVersion else {
            throw NSError(domain: "com.intelryzen.rsd", code: 1)
        }
        return try decodeValue(from: data, cursor: &cursor)
    }
    
    private static func decodeValue(from data: Data, cursor: inout Int) throws -> RemoteXPCValue {
        let rawType: UInt32 = try data.readLE(at: &cursor)
        guard let type = XPCObjectType(rawValue: rawType) else {
            throw NSError(domain: "com.intelryzen.rsd", code: 1)
        }
        print(type)
        
        switch type {
        case .null:
            return .null
        case .bool:
            let value: UInt32 = try data.readLE(at: &cursor)
            return .bool(value == 1)
        case .int64:
            return .int64(try data.readLE(at: &cursor))
        case .uint64:
            return .uint64(try data.readLE(at: &cursor))
        case .double:
            let bits: UInt64 = try data.readLE(at: &cursor)
            return .double(Double(bitPattern: bits))
        case .date:
            let nanos: Int64 = try data.readLE(at: &cursor)
            return .date(Date(timeIntervalSince1970: Double(nanos) / 1_000_000_000))
        case .data:
            let len = Int(try data.readLE(at: &cursor) as UInt32)
            let bytes = try data.readBytes(count: len, at: &cursor)
            cursor = (cursor + 3) & ~3
            return .data(bytes)
        case .string:
            let len = Int(try data.readLE(at: &cursor) as UInt32)
            let rawBytes = try data.readBytes(count: len, at: &cursor)
            cursor = (cursor + 3) & ~3
            let trimmed = rawBytes.last == 0 ? rawBytes.dropLast() : rawBytes[...]
            guard let str = String(data: Data(trimmed), encoding: .utf8) else {
                throw NSError(domain: "com.intelryzen.rsd", code: 1)
            }
            return .string(str)
        case .uuid:
            let bytes = try data.readBytes(count: MemoryLayout<uuid_t>.size, at: &cursor)
            let uuid = bytes.withUnsafeBytes { UUID(uuid: $0.load(as: uuid_t.self)) }
            return .uuid(uuid)
        case .array:
            let len = Int(try data.readLE(at: &cursor) as UInt32)
            var items: [RemoteXPCValue] = []
            items.reserveCapacity(len)
            
            for _ in 0..<len {
                items.append(try decodeValue(from: data, cursor: &cursor))
            }
            return .array(items)
        case .dictionary:
            let len = Int(try data.readLE(at: &cursor) as UInt32)
            var dict: [String:RemoteXPCValue] = [:]
            dict.reserveCapacity(len)
            
            for _ in 0..<len {
                let key = try data.readNullTerminatedString(at: &cursor)
                cursor = (cursor + 3) & ~3
                dict[key] = try decodeValue(from: data, cursor: &cursor)
            }
            
            return .dictionary(dict)
        }
    }
}