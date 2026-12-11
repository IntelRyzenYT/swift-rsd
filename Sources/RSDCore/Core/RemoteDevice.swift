import Foundation
@_spi(Package) import RSDShared
@_spi(Package) import RSDCDTunnel

public actor RemoteDevice: Sendable {
    private let stream: any ByteStream
    private let pairingFile: RPPairingFile
    private let pairingClient: PairingClient

    private var connected = false
    private var cdtunnel: CDTunnel?
    private var rsdServices: [String: RSDServiceInfo]?
    private var udid: String?
    private var cdtunnelTask: Task<CDTunnel, Error>?
    
    internal init(stream: any ByteStream, pairingFile: RPPairingFile) {
        self.stream = stream
        self.pairingFile = pairingFile
        
        self.pairingClient = PairingClient(stream: stream, pairingFile: pairingFile)
    }
    
    public init(host: String, port: UInt16, pairingFile: RPPairingFile) throws {
        let queue = DispatchQueue(label: "com.intelryzen.swiftrsd.remotedevice")
        self.init(stream: 
            try NetworkByteStream(host: host, port: port, queue: queue), 
            pairingFile: pairingFile
        )
    }
    
    public func connect() async throws {
        guard !connected else { return }

        try await pairingClient.connect()
        connected = true
    }
    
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
                deviceIP: RSDConstants.localDevVPNHost,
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
    public func openStream(for service: String) async throws -> any ByteStream {
        let cdtunnel = try await self.establishCDTunnel()
        let rsdServices = try await self.getRSDServices()
        guard let serviceInfo = rsdServices[service] else {
            throw RSDError.serviceNotFound(service)
        }

        return try await cdtunnel.connectToService(info: serviceInfo)
    }
}