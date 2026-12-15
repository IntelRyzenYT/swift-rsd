// Copyright (c) 2026 IntelRyzen
// SPDX-License-Identifier: MPL-2.0

import Foundation

enum HTTP2FrameError: Error {
    case unknownType(UInt8)
}

struct HTTP2Frame {
    enum FrameType: UInt8 {
        case data = 0x0
        case headers = 0x1
        case priority = 0x2
        case rstStream = 0x3
        case settings = 0x4
        case pushPromise = 0x5
        case ping = 0x6
        case goAway = 0x7
        case windowUpdate = 0x8
        case continuation = 0x9
    }
    
    struct Flags: OptionSet {
        let rawValue: UInt8
        static let endStreamOrAck = Flags(rawValue: 0x1)
        static let endHeaders = Flags(rawValue: 0x4)
        static let padded = Flags(rawValue: 0x8)
        static let priority  = Flags(rawValue: 0x20)
    }
    
    let type: FrameType
    let flags: Flags
    let streamID: UInt32
    let payload: Data
    
    func serialize() -> Data {
        var buffer = Data(capacity: 9 + payload.count)
        
        let length = UInt32(payload.count)
        buffer.append(UInt8((length >> 16) & 0xFF))
        buffer.append(UInt8((length >> 8) & 0xFF))
        buffer.append(UInt8(length & 0xFF))
        
        buffer.append(type.rawValue)
        buffer.append(flags.rawValue)
        
        let maskedStreamID = (streamID & 0x7FFFFFFF).bigEndian
        withUnsafeBytes(of: maskedStreamID) { buffer.append(contentsOf: $0) }
        
        buffer.append(payload)
        return buffer
    }
    
    
    static func deserialize(from data: Data) throws -> (frame: HTTP2Frame, bytesConsumed: Int)? {
        guard data.count >= 9 else { return nil }
        
        let start = data.startIndex
        let length = (Int(data[start]) << 16) | (Int(data[start + 1]) << 8) | Int(data[start + 2])
        let totalSize = 9 + length
        
        guard data.count >= totalSize else { return nil }
        
        guard let type = FrameType(rawValue: data[start + 3]) else {
            throw HTTP2FrameError.unknownType(data[start + 3])
        }
        
        let flags = Flags(rawValue: data[start + 4])
        
        let rawStreamID = (UInt32(data[start + 5]) << 24)
                        | (UInt32(data[start + 6]) << 16)
                        | (UInt32(data[start + 7]) << 8)
                        |  UInt32(data[start + 8])
        let streamID = rawStreamID & 0x7FFFFFFF
        
        let payload = data[(start + 9)..<(start + totalSize)]
        let frame = HTTP2Frame(type: type, flags: flags, streamID: streamID, payload: Data(payload))
        return (frame, totalSize)
    }
    
    static func settings(ack: Bool = false) -> HTTP2Frame {
        var payload = Data()
        if !ack {
            var maxConcurrentStreamsID = UInt16(3).bigEndian
            withUnsafeBytes(of: &maxConcurrentStreamsID) { payload.append(contentsOf: $0) }
            var maxConcurrentStreams = UInt32(100).bigEndian
            withUnsafeBytes(of: &maxConcurrentStreams) { payload.append(contentsOf: $0) }

            var initialWindowSizeID = UInt16(4).bigEndian
            withUnsafeBytes(of: &initialWindowSizeID) { payload.append(contentsOf: $0) }
            var initialWindowSize = UInt32(1_048_576).bigEndian
            withUnsafeBytes(of: &initialWindowSize) { payload.append(contentsOf: $0) }
        }

        return HTTP2Frame(
            type: .settings,
            flags: ack ? .endStreamOrAck : [],
            streamID: 0,
            payload: payload
        )
    }
    
    static func windowUpdate(streamID: UInt32, increment: UInt32) -> HTTP2Frame {
        var payload = Data(capacity: 4)
        let maskedIncrement = (increment & 0x7FFFFFFF).bigEndian
        withUnsafeBytes(of: maskedIncrement) { payload.append(contentsOf: $0) }
        return HTTP2Frame(type: .windowUpdate, flags: [], streamID: streamID, payload: payload)
    }
    
    static func remoteXPCHeaders(streamID: UInt32) -> HTTP2Frame {
        return HTTP2Frame(
            type: .headers,
            flags: .endHeaders,
            streamID: streamID,
            payload: Data()
        )
    }
    
}
