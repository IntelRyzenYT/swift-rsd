import Foundation
import Network
import Synchronization
import CryptoKit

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
            Constants.localDevVPNHost,
            Constants.defaultRemotePairingPort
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
}

// public actor DeviceConnection: Sendable {
//     private let pairingFile: RPPairingFile
//     private var connection: NWConnection?
//     private var connectTask: Task<Void, Error>?
//     private let queue = DispatchQueue(label: "com.kurishu.deviceconnection")
    
//     internal(set) public var encryptionKey: SymmetricKey? {
//         didSet {
//             if let encryptionKey {
//                 self.clientKey = HKDF<SHA512>.deriveKey(
//                     inputKeyMaterial: encryptionKey,
//                     salt: Data(),
//                     info: Data("ClientEncrypt-main".utf8),
//                     outputByteCount: 32
//                 )
                
//                 self.serverKey = HKDF<SHA512>.deriveKey(
//                     inputKeyMaterial: encryptionKey,
//                     salt: Data(),
//                     info: Data("ServerEncrypt-main".utf8),
//                     outputByteCount: 32
//                 )
//             }
//         }
//     }
    
//     internal var encryptedSequenceNumber: UInt64 = 0
//     internal var sequenceNumber: UInt64 = 0
    
//     internal var clientKey: SymmetricKey?
//     internal var serverKey: SymmetricKey?
//     /// initialize with an RPPairingFile struct
//     public init(pairingFile: RPPairingFile) async throws {
//         self.pairingFile = pairingFile
//         try await self.performPairVerify()
//         guard let encryptionKey else {
//             throw DeviceConnectionError.invalidState("encryptionKey was nil")
//         } 
//         let b64EncryptionKey = encryptionKey.withUnsafeBytes({ Data($0).base64EncodedString() })
        
//         let resp = try await self.sendEncryptedRequest(JSONSerialization.data(withJSONObject: [
//             "request": [
//                 "_0": [
//                     "createListener": [
//                         "key": b64EncryptionKey,
//                         "transportProtocolType": "tcp"
//                     ]
//                 ]
//             ]
//         ]))
        
//         print(resp)
//     }

//     /// initialize with a URL to an RPPairingFile
//     public init(pairingFileURL: URL) async throws {
//         try await self.init(pairingFile: try RPPairingFile(at: pairingFileURL))
//     }

//     /// function to check whether the DeviceConnection is connected
//     public func ensureConnected() async throws {
//         if connection?.state == .ready { return }

//         if let task = connectTask {
//             return try await task.value
//         }

//         let task = Task {
//             defer { self.connectTask = nil }
//             try await self.connectToLocalDevVPNRemotePairing()
//         }
//         self.connectTask = task
//         try await task.value
//     }

//     private func connectToLocalDevVPNRemotePairing() async throws {
//         let discoveredPorts = try await RemotePairingPortBrowser.discoverPorts(timeout: 2.5)
//         var candidatePorts = discoveredPorts
//         if !candidatePorts.contains(Constants.defaultRemotePairingPort) {
//             candidatePorts.append(Constants.defaultRemotePairingPort)
//         }

//         var lastError: Error?
//         for port in candidatePorts {
//             guard let nwPort = NWEndpoint.Port(rawValue: port) else { continue }
//             let endpoint = NWEndpoint.hostPort(
//                 host: NWEndpoint.Host(Constants.localDevVPNHost),
//                 port: nwPort
//             )
//             do {
//                 try await openTCP(to: endpoint)
//                 return
//             } catch {
//                 lastError = error
//                 connection?.cancel()
//                 connection = nil
//             }
//         }

//         if let lastError {
//             throw lastError
//         }
//         throw POSIXError(.ECONNREFUSED)
//     }

//     private func openTCP(to endpoint: NWEndpoint) async throws {
//         let connection = NWConnection(to: endpoint, using: .tcp)
//         self.connection = connection

//         try await withCheckedThrowingContinuation { continuation in
//             let resumed = Mutex(false)
//             connection.stateUpdateHandler = { state in
//                 let result: Result<Void, Error>? =
//                     switch state {
//                     case .ready:
//                         .success(())
//                     case .failed(let error):
//                         .failure(error)
//                     case .cancelled:
//                         .failure(CancellationError())
//                     default:
//                         nil
//                     }

//                 guard let result else { return }

//                 let shouldResume = resumed.withLock { flag in
//                     guard !flag else { return false }
//                     flag = true
//                     return true
//                 }

//                 if shouldResume {
//                     continuation.resume(with: result)
//                 }
//             }
            
//             connection.start(queue: self.queue)
//         }
//     }

//     /// send plain over socket
//     public func send(_ data: Data) async throws {
//         let envelopedData = try wrapInEnvelope(data, sequenceNumber: sequenceNumber)
//         try await sendEnvelope(envelopedData)
//     }

//     internal func sendEnvelope(_ data: Data) async throws {
//         try await ensureConnected()
//         guard let connection else { throw POSIXError(.ENOTCONN) }

//         guard data.count <= Int(UInt16.max) else {
//             throw POSIXError(.EMSGSIZE)
//         }

//         var length = UInt16(data.count).bigEndian
//         var frame = Data(capacity: Constants.rppairingMagic.count + 2 + data.count)
//         frame.append(Constants.rppairingMagic)
//         withUnsafeBytes(of: &length) { frame.append(contentsOf: $0) }
//         frame.append(data)

//         try await withCheckedThrowingContinuation {
//             (continuation: CheckedContinuation<Void, Error>) in
//             connection.send(
//                 content: frame,
//                 completion: .contentProcessed { error in
//                     if let error {
//                         continuation.resume(throwing: error)
//                     } else {
//                         continuation.resume()
//                     }
//                 })
//         }
//         sequenceNumber += 1
//     }
//     /// Receive one complete RPPairing frame, returning its JSON envelope.
//     public func receive(maxLength: Int = 65536) async throws -> Data {
//         try await ensureConnected()
//         let magic = try await receiveExact(length: Constants.rppairingMagic.count)
//         guard magic == Constants.rppairingMagic else {
//             throw DeviceConnectionError.invalidState("invalid RPPairing frame magic")
//         }

//         let lengthBytes = try await receiveExact(length: 2)
//         let payloadLength = (Int(lengthBytes[0]) << 8) | Int(lengthBytes[1])
//         guard payloadLength <= maxLength else {
//             throw DeviceConnectionError.invalidState("RPPairing frame exceeds receive limit")
//         }
//         return try await receiveExact(length: payloadLength)
//     }

//     private func receiveExact(length: Int) async throws -> Data {
//         guard let connection else { throw POSIXError(.ENOTCONN) }
//         var result = Data()
//         result.reserveCapacity(length)

//         while result.count < length {
//             let remaining = length - result.count
//             let chunk: Data = try await withCheckedThrowingContinuation {
//                 (continuation: CheckedContinuation<Data, Error>) in
//                 connection.receive(minimumIncompleteLength: 1, maximumLength: remaining) {
//                     data, _, isComplete, error in
//                     if let error {
//                         continuation.resume(throwing: error)
//                     } else if let data, !data.isEmpty {
//                         continuation.resume(returning: data)
//                     } else if isComplete {
//                         continuation.resume(throwing: POSIXError(.ECONNRESET))
//                     } else {
//                         continuation.resume(throwing: POSIXError(.EIO))
//                     }
//                 }
//             }
//             result.append(chunk)
//         }
//         return result
//     }

//     /// disconnect from the device
//     public func disconnect() {
//         connectTask?.cancel()
//         connectTask = nil
//         connection?.cancel()
//         connection = nil
//     }

//     // internal getters for extensions
//     internal func getPairingFile() -> RPPairingFile {
//         return self.pairingFile
//     }
// }

// private enum RemotePairingPortDiscoveryError: LocalizedError {
//     case browseFailed(Int)

//     var errorDescription: String? {
//         switch self {
//         case .browseFailed(let code):
//             "Bonjour remote pairing browse failed with code \(code)"
//         }
//     }
// }

private enum RemotePairingPortDiscoveryError: LocalizedError {
    case browseFailed(Int)

    var errorDescription: String? {
        switch self {
        case .browseFailed(let code):
            "Bonjour remote pairing browse failed with code \(code)"
        }
    }
}

/// NetServiceBrowser and its delegates are confined to the main run loop.
private final class RemotePairingPortBrowser: NSObject,
    NetServiceBrowserDelegate,
    NetServiceDelegate,
    @unchecked Sendable
{
    private let browser = NetServiceBrowser()
    private var services: [NetService] = []
    private var ports: [UInt16] = []
    private var continuation: CheckedContinuation<[UInt16], Error>?

    static func discoverPorts(timeout: TimeInterval) async throws -> [UInt16] {
        let search = RemotePairingPortBrowser()
        return try await withCheckedThrowingContinuation { continuation in
            DispatchQueue.main.async {
                search.run(timeout: timeout, continuation: continuation)
            }
        }
    }

    private func run(
        timeout: TimeInterval,
        continuation: CheckedContinuation<[UInt16], Error>
    ) {
        dispatchPrecondition(condition: .onQueue(.main))
        self.continuation = continuation
        browser.delegate = self
        browser.schedule(in: .main, forMode: .common)
        browser.searchForServices(
            ofType: Constants.ServiceTypes.remotePairingServiceType,
            inDomain: "local."
        )
        DispatchQueue.main.asyncAfter(deadline: .now() + timeout) { [self] in
            finish()
        }
    }

    private func finish(error: Error? = nil) {
        guard let continuation else { return }
        self.continuation = nil
        browser.stop()
        services.forEach { $0.stop() }
        if let error {
            continuation.resume(throwing: error)
        } else {
            continuation.resume(returning: ports)
        }
    }

    func netServiceBrowser(
        _ browser: NetServiceBrowser,
        didFind service: NetService,
        moreComing: Bool
    ) {
        services.append(service)
        service.delegate = self
        service.schedule(in: .main, forMode: .common)
        service.resolve(withTimeout: 2)
    }

    func netServiceBrowser(
        _ browser: NetServiceBrowser,
        didNotSearch errorDict: [String: NSNumber]
    ) {
        let code = errorDict[NetService.errorCode]?.intValue ?? 0
        finish(error: RemotePairingPortDiscoveryError.browseFailed(code))
    }

    func netServiceDidResolveAddress(_ sender: NetService) {
        guard let port = UInt16(exactly: sender.port),
              port != 0,
              !ports.contains(port) else {
            return
        }
        ports.append(port)
    }
}
