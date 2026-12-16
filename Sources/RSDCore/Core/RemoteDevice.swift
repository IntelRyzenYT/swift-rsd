// Copyright (c) 2026 IntelRyzen
// SPDX-License-Identifier: MPL-2.0

import Foundation
@_spi(Package) import RSDShared
@_spi(Package) import RSDCDTunnel

public actor RemoteDevice: Sendable {
    private let stream: any ByteStream
    private let pairingFile: RPPairingFile
    private let pairingClient: PairingClient
    private let host: String

    private var connected = false
    private var cdtunnel: CDTunnel?
    private var rsdServices: [String: RSDServiceInfo]?
    private var udid: String?
    private var cdtunnelTask: Task<CDTunnel, Error>?
    
    internal init(stream: any ByteStream, pairingFile: RPPairingFile, host: String) {
        self.stream = stream
        self.pairingFile = pairingFile
        self.host = host
        self.pairingClient = PairingClient(stream: stream, pairingFile: pairingFile)
    }
    
    /// Creates a new RemoteDevice with a host, port, and a pairing file
    ///
    /// - Parameters:
    ///   - host: The IP address of the endpoint, e.g. 10.7.0.1
    ///   - port: The port of the endpoint, e.g. 49152
    ///   - pairingFile: An existing RPPairingFile
    public init(host: String, port: UInt16, pairingFile: RPPairingFile) throws {
        let queue = DispatchQueue(label: "com.intelryzen.swiftrsd.remotedevice")

        self.init(
            stream: try NetworkByteStream(host: host, port: port, queue: queue),
            pairingFile: pairingFile,
            host: host
        )
    }

    /// Creates a new RemoteDevice, discovering any omitted endpoint details.
    ///
    /// - Parameters:
    ///   - host: The IP address of the endpoint, or `nil` to discover it.
    ///   - port: The port of the endpoint, or `nil` to discover it.
    ///   - pairingFile: An existing RPPairingFile
    public init(host: String? = nil, port: UInt16? = nil, pairingFile: RPPairingFile) async throws {
        let endpoint: DiscoveredEndpoint?
        if host == nil || port == nil {
            let discovery = EndpointDiscovery(altIRK: pairingFile.altIRK)
            endpoint = try await discovery.discoverRemotePairEndpoint()
        } else {
            endpoint = nil
        }

        guard let resolvedHost = host ?? endpoint?.host,
              let resolvedPort = port ?? endpoint?.port
        else {
            throw RSDError.invalidState("The remote pairing endpoint could not be resolved")
        }

        let queue = DispatchQueue(label: "com.intelryzen.swiftrsd.remotedevice")
        self.init(
            stream: try NetworkByteStream(host: resolvedHost, port: resolvedPort, queue: queue),
            pairingFile: pairingFile,
            host: resolvedHost
        )
    }
    
    /// Connects to the RemoteDevice
    ///
    /// This is required for most operations to work properly
    public func connect() async throws {
        guard !connected else { return }

        try await pairingClient.connect()
        connected = true
    }
    
    /// Returns all of the available RSD services
    ///
    /// - Returns: A dictionary of RSD services
    public func getRSDServices() async throws -> [String: RSDServiceInfo] {
        if let rsdServices {
            return rsdServices
        }

        let tunnel = try await establishCDTunnel()
        let services = try await tunnel.performRSDHandshake()
        rsdServices = services
        if udid == nil, let handshakeUDID = await tunnel.udid, !handshakeUDID.isEmpty {
            udid = handshakeUDID
        }
        return services
    }

    /// Gets the UDID of the device
    ///
    /// - Returns: A String containing the UDID
    public func getUDID() async throws -> String {
        if let udid {
            return udid
        }

        if let lockdown = try? await connect(to: LockdownClient.self) {
            defer { lockdown.close() }
            if let lockdownUDID = try? await lockdown.getValue(key: "UniqueDeviceID") {
                udid = lockdownUDID
                return lockdownUDID
            }
        }

        let tunnel = try await establishCDTunnel()
        if await tunnel.udid == nil {
            rsdServices = try await tunnel.performRSDHandshake()
        }
        guard let handshakeUDID = await tunnel.udid, !handshakeUDID.isEmpty else {
            throw RSDError.invalidState("The device did not report its UDID")
        }
        udid = handshakeUDID
        return handshakeUDID
    }
    
    private func establishCDTunnel() async throws -> CDTunnel {
        guard connected else {
            throw RSDError.invalidState("A valid connection must before opening a service")
        }
        
        if let cdtunnel {
            return cdtunnel
        }

        if let cdtunnelTask {
            return try await cdtunnelTask.value
        }

        let task = Task {
            guard let handshakeUUID = UUID(uuidString: pairingFile.identifier) else {
                throw RSDError.invalidState("The pairing file identifier is not a valid UUID")
            }

            let listener = try await pairingClient.createTCPListener()
            return try await CDTunnel(
                deviceIP: self.host,
                listenerPort: listener.port,
                psk: listener.psk,
                handshakeUUID: handshakeUUID
            )
        }
        cdtunnelTask = task

        do {
            let tunnel = try await task.value
            cdtunnel = tunnel
            cdtunnelTask = nil
            return tunnel
        } catch {
            cdtunnelTask = nil
            throw error
        }
    }

    
}

extension RemoteDevice: ServiceProvider {
    /// Opens a stream to a named RSD service
    ///
    /// - Parameter service: The RSD service name
    public func openStream(for service: String) async throws -> any ByteStream {
        let cdtunnel = try await self.establishCDTunnel()
        let rsdServices = try await self.getRSDServices()
        guard let serviceInfo = rsdServices[service] else {
            throw RSDError.serviceNotFound(service)
        }

        return try await cdtunnel.connectToService(info: serviceInfo)
    }
}