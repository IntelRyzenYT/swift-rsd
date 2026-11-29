import RSDShared
import Sock
import Foundation

package actor RemoteXPC {
    private var socket: TCPSocket
    private var readBuffer = Data()
    private var receiveTask: Task<Void, Error>?
    private var nextMessageID: UInt64 = 1
    private var pendingReplies: [UInt64: CheckedContinuation<RemoteXPCValue, Error>] = [:]
    
    package init(socket: TCPSocket) {
        self.socket = socket
    }
    
    package func start() async throws {
        var initialBurst = Data(RSDConstants.http2Preface.utf8)
        initialBurst.append(HTTP2Frame.settings().serialize())
        
        initialBurst.append(HTTP2Frame.remoteXPCHeaders(streamID: 1).serialize())
        initialBurst.append(HTTP2Frame.remoteXPCHeaders(streamID: 3).serialize())
        
        let initPayload = RemoteXPCCodec.encodeMessage(
            nil,
            flags: [.alwaysSet, .initHandshake],
            messageID: 0
        )
        initialBurst.append(
            HTTP2Frame(type: .data, flags: [], streamID: 3, payload: initPayload).serialize()
        )
        
        try await socket.write(initialBurst)
        
        receiveTask = Task {
            try await self.receiveLoop()
        }
    }
    
    package func performRSDCheckin() async throws -> RemoteXPCValue {
        let checkinRequest: RemoteXPCValue = .dictionary([
            "Request": .string("RSDCheckin")
        ])
        return try await sendRequest(checkinRequest, streamID: 1)
    }
    
    package func sendRequest(
        _ value: RemoteXPCValue,
        streamID: UInt32 = 1
    ) async throws -> RemoteXPCValue {
        let messageID = nextMessageID
        nextMessageID += 1
        
        let xpcPayload = RemoteXPCCodec.encodeMessage(
            value,
            flags: [.alwaysSet, .dataFlag, .wantingReply],
            messageID: messageID
        )
        
        let frame = HTTP2Frame(
            type: .data,
            flags: [],
            streamID: streamID,
            payload: xpcPayload
        )
        
        return try await withCheckedThrowingContinuation { continuation in
            pendingReplies[messageID] = continuation
            Task {
                do {
                    try await self.socket.write(frame.serialize())
                } catch {
                    if let pending = self.removePendingReply(for: messageID) {
                        pending.resume(throwing: error)
                    }
                }
            }
        }
    }
    
    private func removePendingReply(for messageID: UInt64) -> CheckedContinuation<RemoteXPCValue, Error>? {
        pendingReplies.removeValue(forKey: messageID)
    }
    
    private func receiveLoop() async throws {
        while !Task.isCancelled {
            guard let chunk = await socket.read(), !chunk.isEmpty else { break }
            readBuffer.append(chunk)
            
            while let (frame, consumed) = HTTP2Frame.deserialize(from: readBuffer) {
                readBuffer.removeFirst(consumed)
                try await handleFrame(frame)
            }
        }
    }
    
    private func handleFrame(_ frame: HTTP2Frame) async throws {
        switch frame.type {
        case .settings:
            if !frame.flags.contains(.endStreamOrAck) {
                try await socket.write(HTTP2Frame.settings(ack: true).serialize())
            }
            
        case .ping:
            if !frame.flags.contains(.endStreamOrAck) {
                let pong = HTTP2Frame(type: .ping, flags: .endStreamOrAck, streamID: 0, payload: frame.payload)
                try await socket.write(pong.serialize())
            }
            
        case .data:
            if !frame.payload.isEmpty {
                let increment = UInt32(frame.payload.count)
                var updates = HTTP2Frame.windowUpdate(streamID: 0, increment: increment).serialize()
                updates.append(HTTP2Frame.windowUpdate(streamID: frame.streamID, increment: increment).serialize())
                try await socket.write(updates)
                
                let (_, messageID, body) = try RemoteXPCCodec.decodeMessage(frame.payload)
                
                if let body,
                   let continuation = pendingReplies.removeValue(forKey: messageID) {
                    continuation.resume(returning: body)
                }
            }
            
        case .goAway, .rstStream:
            receiveTask?.cancel()
            
        default:
            break
        }
    }
}