import Foundation
import Network
import CryptoKit

import RSDCDTunnel
import RSDRemoteXPC
import Sock
import RSDShared

public struct RPPairingFile: Codable, Sendable {
    var privateKey: Data
    var publicKey: Data
    var identifier: String

    enum CodingKeys: String, CodingKey {
        case privateKey = "private_key"
        case publicKey = "public_key"
        case identifier  //remain unchanged
    }

    public init(at pairingFileURL: URL) throws {
        let pairingFileData = try Data(contentsOf: pairingFileURL)
        self = try PropertyListDecoder().decode(RPPairingFile.self, from: pairingFileData)
    }
}

public actor DeviceConnection: Sendable {
    private let pairingFile: RPPairingFile
    
    private let transport: RPPairingTransport
    internal var cryptoSession: RPPairingCryptoSession?
    internal(set) public var encryptionKey: SymmetricKey?
    
    /// Allows for custom ip and port for communication
    public enum DeviceConnectionConfiguration: Sendable {
        case ipAndPort(String, UInt16)

        public static let normal = Self.ipAndPort(
            RSDConstants.localDevVPNHost,
            RSDConstants.defaultRemotePairingPort
        )

        var host: String {
            switch self {
            case let .ipAndPort(ip, _): return ip
            }
        }

        var port: UInt16 {
            switch self {
            case let .ipAndPort(_, port): return port
            }
        }
    }
    
    internal let configuration: DeviceConnectionConfiguration
    
    /// initialize with an RPPairingFile struct
    public init(pairingFile: RPPairingFile, configuration: DeviceConnectionConfiguration = .normal) async throws {
        self.pairingFile = pairingFile
        self.configuration = configuration
        self.transport = RPPairingTransport(configuration: configuration)
        try await self.performPairVerify()
    }

    /// initialize with a URL to an RPPairingFile
    public init(pairingFileURL: URL, configuration: DeviceConnectionConfiguration = .normal) async throws {
        try await self.init(pairingFile: try RPPairingFile(at: pairingFileURL), configuration: configuration)
    }
    
    /// perform a pair verify handshake
    public func performPairVerify() async throws {
        let encryptionKey: SymmetricKey
        do {
            encryptionKey = try await transport.performPairVerify(pairingFile: self.pairingFile)
        } catch PairVerifyError.pairVerifyFailed {
            try await transport.send(buildPairVerifyFailedEvent())
            throw PairVerifyError.pairVerifyFailed
        }
        
        self.encryptionKey = encryptionKey
        self.cryptoSession = .init(encryptionKey: encryptionKey)
    }
    
    /// function to check whether the DeviceConnection is connected
    public func ensureConnected() async throws {
        try await transport.ensureConnected()
    }

    /// send plain over socket
    public func send(_ data: Data) async throws {
        try await transport.send(data)
    }

    internal func sendEncryptedMessage(_ ciphertext: Data) async throws {
        try await transport.sendEncrypted(ciphertext)
    }

    /// Receive one complete RPPairing frame, returning its JSON envelope.
    public func receivePacket() async throws -> RPPairingPacket {
        return try await transport.receivePacket()
    }
    
    /// disconnect from the device
    public func disconnect() async throws {
        try await transport.disconnect()
    }

    /// get all services from it
    public func getServices() async throws -> [String: Any]? {
        guard let socket = try await connectToRSD() else { return nil }
        guard let handshakeUUID = UUID(uuidString: pairingFile.identifier) else {
            throw RSDError.invalidState("The pairing file identifier is not a valid UUID")
        }
        let remoteXPC = RemoteXPC(socket: socket, handshakeUUID: handshakeUUID)

        try await remoteXPC.start()

        let rsdServices = try await remoteXPC.performRSDHandshake()

        guard case let .dictionary(dict) = rsdServices else {
            return nil
        }

        return dict
    }

    // internal stuff for extension
    internal func getPairingFile() -> RPPairingFile {
        return self.pairingFile
    }
    
    internal func withUnwrappedCryptoSession<T>(body: @escaping (RPPairingCryptoSession) async throws -> T) async throws -> T {
        guard let unwrapped = self.cryptoSession else {
            throw RSDError.invalidState("The Crypto Session was nil! Make sure that performPairVerify has been called successfully")
        }
        
        return try await body(unwrapped)
    }
    
    internal func getTransport() -> RPPairingTransport {
        return self.transport
    }
}
