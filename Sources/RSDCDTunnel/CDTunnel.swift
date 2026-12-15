// Copyright (c) 2026 IntelRyzen
// SPDX-License-Identifier: MPL-2.0

import Foundation
import Network
import CryptoKit
import Security
import Mutex
import Sock
@_spi(Package) import RSDShared
@_spi(Package) import RSDRemoteXPC

@_spi(Package) public struct CDTunnelRequests: Sendable {
    @_spi(Package) public struct HandshakeRequest: Codable {
        var type = "clientHandshakeRequest"
        var mtu = 16000
        
        static func create() throws -> Data {
            return try JSONEncoder().encode(self.init())
        }
    }
}

private enum CDTunnelError: Error {
    case invalidMagic
    case invalidResponse(String)
    case invalidMTU
    case connectionClosed
    case invalidIPv6Packet
    case invalidTunnelAddress
    case tunnelNotEstablished
}

private struct CDTunnelHandshakeResponse: Decodable {
    struct ClientParameters: Decodable {
        let address: String
        let mtu: UInt16
    }

    let clientParameters: ClientParameters
    let serverAddress: String
    let serverRSDPort: UInt16
}

@_spi(Package) public struct CDTunnelInfo: Sendable {
    @_spi(Package) public let clientAddress: String
    @_spi(Package) public let serverAddress: String
    @_spi(Package) public let mtu: UInt16
    @_spi(Package) public let serverRSDPort: UInt16
}

@_spi(Package) public actor CDTunnel {
    private let stream: PacketByteStream<CDTunnelPacket>
    private let stack: SockStack
    private let handshakeUUID: UUID

    private var tunnelInfo: CDTunnelInfo?
    @_spi(Package) public private(set) var udid: String?

    private var cdTunnelEstablished: Bool = false
    
    private func establishCDTunnel() async throws {
        guard !cdTunnelEstablished else { return }
        
        try await self.stream.sendPlain(try CDTunnelRequests.HandshakeRequest.create())
        let receivedContents = try await self.stream.receivePacket().content
        let response = try JSONDecoder().decode(CDTunnelHandshakeResponse.self, from: receivedContents)
        
        self.tunnelInfo = CDTunnelInfo(
            clientAddress: response.clientParameters.address,
            serverAddress: response.serverAddress,
            mtu: response.clientParameters.mtu,
            serverRSDPort: response.serverRSDPort
        )
        
        cdTunnelEstablished = true
    }
    
    @_spi(Package) public init(
        deviceIP: String,
        listenerPort: UInt16,
        psk: SymmetricKey,
        identity: Data = Data(),
        handshakeUUID: UUID,
        parameters: NWParameters? = nil
    ) async throws {
        let queue = DispatchQueue(label: "com.intelryzen.swiftrsd.cdtunnel.transport")
        let networkParameters = parameters ?? makeTLSParameters(
            psk: psk,
            identity: identity
        )
        let networkStream = try NetworkByteStream(
            host: deviceIP,
            port: listenerPort,
            parameters: networkParameters,
            queue: queue
        )
        let stream = PacketByteStream<CDTunnelPacket>(wrapping: networkStream)

        self.stream = stream
        self.stack = SockStack(adapter: stream)
        self.handshakeUUID = handshakeUUID
        
        try await establishCDTunnel()
    }
    
    @_spi(Package) public func performRSDHandshake() async throws -> [String: RSDServiceInfo] {
        guard let tunnelInfo else {
            throw CDTunnelError.tunnelNotEstablished
        }

        let socket = try await connect(
            localIP: tunnelInfo.clientAddress,
            localPort: UInt16.random(in: 49152...65535),
            remoteIP: tunnelInfo.serverAddress,
            remotePort: tunnelInfo.serverRSDPort
        )
        defer {
            Task {
                await socket.close()
            }
        }

        let remoteXPC = RemoteXPC(
            socket: socket,
            handshakeUUID: handshakeUUID
        )
        try await remoteXPC.start()

        let response = try await remoteXPC.performRSDHandshake()
        guard case let .dictionary(responseFields) = response,
              case let .dictionary(services)? = responseFields["Services"] else {
            throw CDTunnelError.invalidResponse("expected a Services dictionary")
        }

        if case let .dictionary(properties)? = responseFields["Properties"],
           case let .string(udid)? = properties["UniqueDeviceID"] {
            self.udid = udid
        }

        var result: [String: RSDServiceInfo] = [:]
        for (serviceName, value) in services {
            guard case let .dictionary(service) = value,
                  let port = Self.servicePort(from: service["Port"]) else {
                throw CDTunnelError.invalidResponse("service \(serviceName) is not a valid remote service")
            }

            let properties: [String: RemoteXPCValue]
            if case let .dictionary(value)? = service["Properties"] {
                properties = value
            } else {
                properties = [:]
            }
            let usesRemoteXPC: Bool
            if case let .bool(value)? = properties["UsesRemoteXPC"] {
                usesRemoteXPC = value
            } else {
                usesRemoteXPC = false
            }

            result[serviceName] = RSDServiceInfo(
                serviceName: serviceName,
                port: port,
                usesRemoteXPC: usesRemoteXPC
            )
        }

        return result
    }
    
    @_spi(Package) public func connectToService(info: RSDServiceInfo) async throws -> any ByteStream {
        guard let tunnelInfo else {
            throw CDTunnelError.tunnelNotEstablished
        }

        let ephemeralPort = UInt16.random(in: 49152...65535)
        let socket = try await self.connect(
            localIP: tunnelInfo.clientAddress,
            localPort: ephemeralPort,
            remoteIP: tunnelInfo.serverAddress,
            remotePort: info.port
        )
        return TCPSocketByteStream(socket: socket)
    }
    
    @_spi(Package) public func connectToPort(port: UInt16) async throws -> any ByteStream {
        guard let tunnelInfo else {
            throw CDTunnelError.tunnelNotEstablished
        }

        let ephemeralPort = UInt16.random(in: 49152...65535)
        let socket = try await connect(
            localIP: tunnelInfo.clientAddress,
            localPort: ephemeralPort,
            remoteIP: tunnelInfo.serverAddress,
            remotePort: port
        )
        return TCPSocketByteStream(socket: socket)
    }
    
    private func connect(
        localIP: String,
        localPort: UInt16,
        remoteIP: String,
        remotePort: UInt16
    ) async throws -> TCPSocket {
        guard let localAddress = IPv6Address(string: localIP),
              let remoteAddress = IPv6Address(string: remoteIP) else {
            throw CDTunnelError.invalidTunnelAddress
        }

        await stack.start()
        return try await stack.connect(
            localIP: localAddress,
            localPort: localPort,
            remoteIP: remoteAddress,
            remotePort: remotePort
        )
    }

    private static func servicePort(from value: RemoteXPCValue?) -> UInt16? {
        guard case let .string(rawPort)? = value,
              let port = UInt16(rawPort),
              port != 0 else {
            return nil
        }
        return port
    }
}

