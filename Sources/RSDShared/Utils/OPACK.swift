// Copyright (c) 2026 IntelRyzen
// SPDX-License-Identifier: MPL-2.0

// based on the opack implementation in https://github.com/jkcoxson/idevice
import Foundation

@_spi(Package) public enum OPACKError: Error {
    case unexpectedEnd
    case trailingBytes
    case invalidString
    case invalidKey
    case invalidReference
    case unsupportedTag(UInt8)
}

@_spi(Package) public indirect enum OPACK: Equatable, Sendable {
    case bool(Bool)
    case int(UInt64)
    case float(Float)
    case double(Double)
    case string(String)
    case data(Data)
    case array([OPACK])
    case dictionary([(String, OPACK)])

    @_spi(Package) public static func == (lhs: OPACK, rhs: OPACK) -> Bool {
        switch (lhs, rhs) {
        case let (.bool(a), .bool(b)): return a == b
        case let (.int(a), .int(b)): return a == b
        case let (.float(a), .float(b)): return a == b
        case let (.double(a), .double(b)): return a == b
        case let (.string(a), .string(b)): return a == b
        case let (.data(a), .data(b)): return a == b
        case let (.array(a), .array(b)): return a == b
        case let (.dictionary(a), .dictionary(b)):
            return a.count == b.count && zip(a, b).allSatisfy { $0.0 == $1.0 && $0.1 == $1.1 }
        default: return false
        }
    }

    @_spi(Package) public subscript(key: String) -> OPACK? {
        guard case let .dictionary(pairs) = self else { return nil }
        return pairs.first { $0.0 == key }?.1
    }

    @_spi(Package) public var string: String? {
        if case let .string(value) = self { return value }
        return nil
    }

    @_spi(Package) public var data: Data? {
        if case let .data(value) = self { return value }
        return nil
    }

    @_spi(Package) public func encoded() -> Data {
        var out = Data()
        encode(into: &out)
        return out
    }

    private func encode(into out: inout Data) {
        switch self {
        case let .bool(value):
            out.append(value ? 0x01 : 0x02)
        case let .int(value):
            if value <= 0x27 {
                out.append(UInt8(value) + 8)
            } else if value <= UInt64(UInt8.max) {
                out.append(contentsOf: [0x30, UInt8(value)])
            } else if value <= UInt64(UInt32.max) {
                out.append(0x32)
                out.append(Self.littleEndian(value, count: 4))
            } else {
                out.append(0x33)
                out.append(Self.littleEndian(value, count: 8))
            }
        case let .float(value):
            out.append(0x35)
            out.append(Self.littleEndian(UInt64(value.bitPattern.bigEndian), count: 4))
        case let .double(value):
            out.append(0x36)
            out.append(Self.littleEndian(value.bitPattern.bigEndian, count: 8))
        case let .string(value):
            Self.encodeSized(Data(value.utf8), inline: 0x40, sized: 0x61, into: &out)
        case let .data(value):
            Self.encodeSized(value, inline: 0x70, sized: 0x91, into: &out)
        case let .array(items):
            out.append(items.count < 15 ? 0xD0 + UInt8(items.count) : 0xDF)
            for item in items { item.encode(into: &out) }
            if items.count > 14 { out.append(0x03) }
        case let .dictionary(pairs):
            out.append(pairs.count < 15 ? 0xE0 + UInt8(pairs.count) : 0xEF)
            for (key, value) in pairs {
                OPACK.string(key).encode(into: &out)
                value.encode(into: &out)
            }
            if pairs.count > 14 { out.append(0x03) }
        }
    }

    private static func encodeSized(_ bytes: Data, inline: UInt8, sized: UInt8, into out: inout Data) {
        let count = bytes.count
        if count <= 0x20 {
            out.append(inline + UInt8(count))
        } else if count <= 0xFF {
            out.append(contentsOf: [sized, UInt8(count)])
        } else if count <= 0xFFFF {
            out.append(sized + 1)
            out.append(littleEndian(UInt64(count), count: 2))
        } else if count <= 0xFFFF_FFFF {
            out.append(sized + 2)
            out.append(littleEndian(UInt64(count), count: 4))
        } else {
            out.append(sized + 3)
            out.append(littleEndian(UInt64(count), count: 8))
        }
        out.append(bytes)
    }

    private static func littleEndian(_ value: UInt64, count: Int) -> Data {
        Data((0..<count).map { UInt8(truncatingIfNeeded: value >> (8 * UInt64($0))) })
    }

    @_spi(Package) public static func decode(_ data: Data) throws -> OPACK {
        var reader = Reader(bytes: [UInt8](data))
        let value = try reader.value()
        guard reader.offset == reader.bytes.count else {
            throw OPACKError.trailingBytes
        }
        return value
    }

    private struct Reader {
        let bytes: [UInt8]
        var offset = 0
        var objects: [OPACK] = []

        mutating func value() throws -> OPACK {
            let tag = try byte()
            switch tag {
            case 0x01: return .bool(true)
            case 0x02: return .bool(false)
            case 0x08...0x2F: return .int(UInt64(tag - 8))
            case 0x30: return remember(.int(try integer(1)))
            case 0x31: return remember(.int(try integer(2)))
            case 0x32: return remember(.int(try integer(4)))
            case 0x33: return remember(.int(try integer(8)))
            case 0x35:
                return remember(.float(Float(bitPattern: UInt32(try integer(4)).byteSwapped)))
            case 0x36:
                return remember(.double(Double(bitPattern: try integer(8).byteSwapped)))
            case 0x40...0x64:
                let length = try sizedLength(tag, inline: 0x40, sized: 0x61)
                guard let string = String(bytes: try read(length), encoding: .utf8) else {
                    throw OPACKError.invalidString
                }
                return remember(.string(string))
            case 0x70...0x94:
                let length = try sizedLength(tag, inline: 0x70, sized: 0x91)
                return remember(.data(Data(try read(length))))
            case 0xA0...0xC0:
                return try lookup(Int(tag - 0xA0))
            case 0xC1: return try lookup(Int(try integer(1)))
            case 0xC2: return try lookup(Int(try integer(2)))
            case 0xC3: return try lookup(Int(try integer(4)))
            case 0xC4: return try lookup(Int(try integer(8)))
            case 0xD0...0xDF:
                var items: [OPACK] = []
                if tag == 0xDF {
                    while try peek() != 0x03 { items.append(try value()) }
                    offset += 1
                } else {
                    for _ in 0..<Int(tag - 0xD0) { items.append(try value()) }
                }
                return .array(items)
            case 0xE0...0xEF:
                var pairs: [(String, OPACK)] = []
                if tag == 0xEF {
                    while try peek() != 0x03 { pairs.append(try pair()) }
                    offset += 1
                } else {
                    for _ in 0..<Int(tag - 0xE0) { pairs.append(try pair()) }
                }
                return .dictionary(pairs)
            default:
                throw OPACKError.unsupportedTag(tag)
            }
        }

        private mutating func pair() throws -> (String, OPACK) {
            guard let key = try value().string else {
                throw OPACKError.invalidKey
            }
            return (key, try value())
        }

        private mutating func remember(_ value: OPACK) -> OPACK {
            if !objects.contains(value) { objects.append(value) }
            return value
        }

        private func lookup(_ index: Int) throws -> OPACK {
            guard index < objects.count else {
                throw OPACKError.invalidReference
            }
            return objects[index]
        }

        private mutating func sizedLength(_ tag: UInt8, inline: UInt8, sized: UInt8) throws -> Int {
            switch tag {
            case inline..<sized: return Int(tag - inline)
            case sized: return Int(try integer(1))
            case sized + 1: return Int(try integer(2))
            case sized + 2: return Int(try integer(4))
            default: return Int(try integer(8))
            }
        }

        private mutating func byte() throws -> UInt8 {
            guard offset < bytes.count else { throw OPACKError.unexpectedEnd }
            defer { offset += 1 }
            return bytes[offset]
        }

        private func peek() throws -> UInt8 {
            guard offset < bytes.count else { throw OPACKError.unexpectedEnd }
            return bytes[offset]
        }

        private mutating func read(_ count: Int) throws -> [UInt8] {
            guard count >= 0, count <= bytes.count - offset else {
                throw OPACKError.unexpectedEnd
            }
            defer { offset += count }
            return Array(bytes[offset..<offset + count])
        }

        private mutating func integer(_ count: Int) throws -> UInt64 {
            try read(count).enumerated().reduce(0) { $0 | UInt64($1.element) << (8 * UInt64($1.offset)) }
        }
    }
}
