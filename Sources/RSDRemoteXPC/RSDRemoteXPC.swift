// Copyright (c) 2026 IntelRyzen
// SPDX-License-Identifier: MPL-2.0

@_spi(Package) import RSDShared
import Sock
import Foundation

@_spi(Package) public actor RemoteXPC {
    private enum Phase: String {
        case startup
        case rsdHandshake = "RSD handshake"
    }

    private enum ConnectionError: LocalizedError {
        case socketClosed
        case streamReset(streamID: UInt32, errorCode: UInt32?)
        case peerGoAway(phase: Phase, lastStreamID: UInt32?, errorCode: UInt32?, debugData: Data)

        var errorDescription: String? {
            switch self {
            case .socketClosed:
                return "RemoteXPC TCP byte stream closed before the handshake completed"
            case let .streamReset(streamID, errorCode):
                return "RemoteXPC peer sent RST_STREAM for stream \(streamID), error code \(errorCode.map(String.init) ?? "unavailable")"
            case let .peerGoAway(phase, lastStreamID, errorCode, debugData):
                let debug = debugData.map { String(format: "%02x", $0) }.joined()
                return "RemoteXPC peer sent GOAWAY during \(phase.rawValue) (last stream \(lastStreamID.map(String.init) ?? "unavailable"), error code \(errorCode.map(String.init) ?? "unavailable"), debug data \(debug.isEmpty ? "none" : debug))"
            }
        }
    }

    private static let rootChannel: UInt32 = 1
    private static let replyChannel: UInt32 = 3
    private static let rootMessageID: UInt64 = 1
    private static let initialMessageID: UInt64 = 0
    private static let defaultWindow: Int64 = 65_535
    private static let maxFrameSize = 16_384

    private let socket: TCPSocket
    private let handshakeUUID: UUID
    private var phase = Phase.startup
    private var started = false
    private var readBuffer = Data()
    private var partialMessages: [UInt32: Data] = [:]
    private var receivedMessages: [UInt32: [RemoteXPCValue]] = [:]
    private var connectionSendWindow = defaultWindow
    private var peerInitialWindow = defaultWindow
    private var streamSendWindows: [UInt32: Int64] = [:]
    private var receivedSettingsFrame = false

    @_spi(Package) public init(socket: TCPSocket, handshakeUUID: UUID) {
        self.socket = socket
        self.handshakeUUID = handshakeUUID
    }

    @_spi(Package) public func start() async throws {
        guard !started else { return }

        try await socket.write(Data(RSDConstants.http2Preface.utf8))
        for frame in Self.handshakeFrames() {
            try await socket.write(frame)
        }
        while !receivedSettingsFrame {
            try await pump()
        }
        started = true
    }

    @_spi(Package) public func performRSDHandshake() async throws -> RemoteXPCValue {
        guard started else {
            throw NSError(domain: "com.intelryzen.rsd", code: 2)
        }

        phase = .rsdHandshake
        try await sendData(
            Self.rsdPeerHandshakeMessage(uuid: handshakeUUID),
            streamID: Self.rootChannel
        )
        return try await receiveMessage(from: [Self.rootChannel, Self.replyChannel])
    }

    @_spi(Package) public func sendRequest(
        _ value: RemoteXPCValue,
        streamID: UInt32 = 1
    ) async throws -> RemoteXPCValue {
        guard started else {
            throw NSError(domain: "com.intelryzen.rsd", code: 2)
        }

        try await sendXPCMessage(
            value,
            flags: [.alwaysSet, .dataFlag, .wantingReply],
            streamID: streamID
        )
        return try await receiveMessage(from: streamID)
    }

    @_spi(Package) public static func initialHandshakeData() -> Data {
        var data = Data(RSDConstants.http2Preface.utf8)
        for frame in handshakeFrames() {
            data.append(frame)
        }
        return data
    }

    private static func handshakeFrames() -> [Data] {
        let emptyRootDictionary = RemoteXPCCodec.encodeMessage(
            .dictionary([:]),
            flags: [.alwaysSet],
            messageID: initialMessageID
        )
        let replyInit = RemoteXPCCodec.encodeMessage(
            nil,
            flags: [.alwaysSet, .initHandshake],
            messageID: initialMessageID
        )
        let rootTerminator = RemoteXPCCodec.encodeMessage(
            nil,
            flags: .rootChannelTerminator,
            messageID: initialMessageID
        )

        return [
            HTTP2Frame.settings().serialize(),
            HTTP2Frame.windowUpdate(streamID: 0, increment: 983_041).serialize(),
            HTTP2Frame.remoteXPCHeaders(streamID: rootChannel).serialize(),
            HTTP2Frame(type: .data, flags: [], streamID: rootChannel, payload: emptyRootDictionary).serialize(),
            HTTP2Frame.remoteXPCHeaders(streamID: replyChannel).serialize(),
            HTTP2Frame(type: .data, flags: [], streamID: rootChannel, payload: rootTerminator).serialize(),
            HTTP2Frame(type: .data, flags: [], streamID: replyChannel, payload: replyInit).serialize()
        ]
    }

    @_spi(Package) public static func rsdPeerHandshake(uuid: UUID) -> RemoteXPCValue {
        .dictionary([
            "MessageType": .string("Handshake"),
            "MessagingProtocolVersion": .uint64(7),
            "UUID": .uuid(uuid),
            "Properties": .dictionary([
                "RemoteXPCVersionFlags": .uint64(0x0100_0000_0000_0006),
                "SensitivePropertiesVisible": .bool(true)
            ]),
            "Services": .dictionary([:])
        ])
    }

    @_spi(Package) public static func rsdPeerHandshakeMessage(uuid: UUID) -> Data {
        RemoteXPCCodec.encodeMessage(
            rsdPeerHandshake(uuid: uuid),
            flags: [.alwaysSet, .dataFlag],
            messageID: rootMessageID
        )
    }

    private func sendXPCMessage(
        _ value: RemoteXPCValue,
        flags: RemoteXPCFlags,
        streamID: UInt32
    ) async throws {
        let payload = RemoteXPCCodec.encodeMessage(
            value,
            flags: flags,
            messageID: Self.rootMessageID
        )
        try await sendData(payload, streamID: streamID)
    }

    private func sendData(_ payload: Data, streamID: UInt32) async throws {
        if payload.isEmpty {
            try await socket.write(
                HTTP2Frame(type: .data, flags: [], streamID: streamID, payload: Data()).serialize()
            )
            return
        }

        var offset = 0
        while offset < payload.count {
            let end = min(offset + Self.maxFrameSize, payload.count)
            let chunk = payload.subdata(in: offset..<end)
            let window = streamSendWindows[streamID] ?? peerInitialWindow
            if streamSendWindows[streamID] == nil {
                streamSendWindows[streamID] = window
            }

            if connectionSendWindow < Int64(chunk.count) || window < Int64(chunk.count) {
                try await pump()
                continue
            }

            let frame = HTTP2Frame(
                type: .data,
                flags: [],
                streamID: streamID,
                payload: chunk
            )
            try await socket.write(frame.serialize())
            connectionSendWindow -= Int64(chunk.count)
            streamSendWindows[streamID, default: window] -= Int64(chunk.count)
            offset = end
        }
    }

    private func receiveMessage(from streamID: UInt32) async throws -> RemoteXPCValue {
        try await receiveMessage(from: [streamID])
    }

    private func receiveMessage(from streamIDs: [UInt32]) async throws -> RemoteXPCValue {
        while true {
            for streamID in streamIDs {
                if var messages = receivedMessages[streamID], !messages.isEmpty {
                    let message = messages.removeFirst()
                    receivedMessages[streamID] = messages
                    return message
                }
            }
            try await pump()
        }
    }

    private func pump() async throws {
        let frame = try await nextFrame()

        switch frame.type {
        case .settings:
            receivedSettingsFrame = true
            if !frame.flags.contains(.endStreamOrAck) {
                try applyPeerSettings(frame.payload)
                try await socket.write(HTTP2Frame.settings(ack: true).serialize())
            }

        case .windowUpdate:
            guard frame.payload.count == 4 else {
                throw NSError(domain: "com.intelryzen.rsd", code: 3)
            }
            let increment = frame.payload.reduce(UInt32(0)) { ($0 << 8) | UInt32($1) } & 0x7FFF_FFFF
            if frame.streamID == 0 {
                connectionSendWindow += Int64(increment)
            } else {
                streamSendWindows[frame.streamID, default: peerInitialWindow] += Int64(increment)
            }

        case .data:
            var buffered = partialMessages[frame.streamID, default: Data()]
            buffered.append(frame.payload)
            let messages = try RemoteXPCCodec.decodeMessages(from: &buffered)
            partialMessages[frame.streamID] = buffered

            for (_, _, body) in messages {
                guard let body, !Self.isEmptyKeepalive(body) else { continue }
                receivedMessages[frame.streamID, default: []].append(body)
            }

            if !frame.payload.isEmpty {
                let increment = UInt32(frame.payload.count)
                var updates = HTTP2Frame.windowUpdate(streamID: 0, increment: increment).serialize()
                updates.append(
                    HTTP2Frame.windowUpdate(streamID: frame.streamID, increment: increment).serialize()
                )
                try await socket.write(updates)
            }

        case .rstStream:
            throw ConnectionError.streamReset(
                streamID: frame.streamID,
                errorCode: Self.readUInt32(frame.payload, at: 0)
            )

        case .goAway:
            let lastStreamID = Self.readUInt32(frame.payload, at: 0).map { $0 & 0x7FFF_FFFF }
            throw ConnectionError.peerGoAway(
                phase: phase,
                lastStreamID: lastStreamID,
                errorCode: Self.readUInt32(frame.payload, at: 4),
                debugData: frame.payload.count > 8 ? Data(frame.payload.dropFirst(8)) : Data()
            )

        case .headers:
            break

        case .priority, .pushPromise, .ping, .continuation:
            throw NSError(domain: "com.intelryzen.rsd", code: 4)
        }
    }

    private func applyPeerSettings(_ payload: Data) throws {
        guard payload.count.isMultiple(of: 6) else {
            throw NSError(domain: "com.intelryzen.rsd", code: 5)
        }

        var offset = 0
        while offset < payload.count {
            let identifier = (UInt16(payload[offset]) << 8) | UInt16(payload[offset + 1])
            let value = payload[offset + 2..<offset + 6].reduce(UInt32(0)) {
                ($0 << 8) | UInt32($1)
            }
            if identifier == 4 {
                let newWindow = Int64(value)
                let delta = newWindow - peerInitialWindow
                peerInitialWindow = newWindow
                for streamID in Array(streamSendWindows.keys) {
                    streamSendWindows[streamID, default: newWindow] += delta
                }
            } else if identifier != 3 {
                throw NSError(domain: "com.intelryzen.rsd", code: 6)
            }
            offset += 6
        }
    }

    private func nextFrame() async throws -> HTTP2Frame {
        while true {
            if let (frame, consumed) = try HTTP2Frame.deserialize(from: readBuffer) {
                readBuffer.removeFirst(consumed)
                return frame
            }

            guard let chunk = await socket.read(), !chunk.isEmpty else {
                throw ConnectionError.socketClosed
            }
            readBuffer.append(chunk)
        }
    }

    private static func readUInt32(_ data: Data, at offset: Int) -> UInt32? {
        guard offset >= 0, data.count >= offset + 4 else { return nil }
        return data[offset..<offset + 4].reduce(UInt32(0)) { ($0 << 8) | UInt32($1) }
    }

    private static func isEmptyKeepalive(_ value: RemoteXPCValue) -> Bool {
        guard case let .dictionary(dictionary) = value else { return false }
        return dictionary.isEmpty
    }
}
