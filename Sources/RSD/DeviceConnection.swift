import Foundation
import Network
import Synchronization
import CryptoKit

public struct RPPairingFile: Codable, Sendable {
    var privateKey: String
    var publicKey: String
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
    private var connection: NWConnection?
    private var connectTask: Task<Void, Error>?
    private var bufferedJSONData = Data()
    private let queue = DispatchQueue(label: "com.kurishu.deviceconnection")
    
    internal(set) public var encryptionKey: SymmetricKey? {
        didSet {
            if let encryptionKey {
                self.clientKey = HKDF<SHA512>.deriveKey(
                    inputKeyMaterial: encryptionKey,
                    salt: Data(),
                    info: Data("ClientEncrypt-main".utf8),
                    outputByteCount: 32
                )
                
                self.serverKey = HKDF<SHA512>.deriveKey(
                    inputKeyMaterial: encryptionKey,
                    salt: Data(),
                    info: Data("ServerEncrypt-main".utf8),
                    outputByteCount: 32
                )
            }
        }
    }
    
    internal var encryptedSequenceNumber: UInt64 = 0
    
    internal var clientKey: SymmetricKey?
    internal var serverKey: SymmetricKey?
    /// initialize with an RPPairingFile struct
    init(pairingFile: RPPairingFile) async throws {
        self.pairingFile = pairingFile
        try await self.performPairVerify()
    }

    /// initialize with a URL to an RPPairingFile
    init(pairingFileURL: URL) async throws {
        try await self.init(pairingFile: try RPPairingFile(at: pairingFileURL))
    }

    /// function to check whether the DeviceConnection is connected
    public func ensureConnected() async throws {
        if connection?.state == .ready { return }

        if let task = connectTask {
            return try await task.value
        }

        let task = Task {
            defer { self.connectTask = nil }
            let endpoint = try await self.discoverEndpoint()
            try await self.openTCP(to: endpoint)
        }
    }
    private func discoverEndpoint() async throws -> NWEndpoint {
        try await withCheckedThrowingContinuation { continuation in
            let descriptor = NWBrowser.Descriptor.bonjour(
                type: Constants.ServiceTypes.remotePairingServiceType, domain: nil)
            let browser = NWBrowser(for: descriptor, using: .tcp)
            let resumed = Mutex(false)

            browser.browseResultsChangedHandler = { results, _ in
                guard let target = results.first else { return }

                let shouldResume = resumed.withLock { flag in
                    guard !flag else { return false }
                    flag = true
                    return true
                }

                if shouldResume {
                    browser.cancel()
                    continuation.resume(returning: target.endpoint)
                }
            }

            browser.stateUpdateHandler = { state in
                if case .failed(let error) = state {
                    let shouldResume = resumed.withLock { flag in
                        guard !flag else { return false }
                        flag = true
                        return true
                    }

                    if shouldResume {
                        browser.cancel()
                        continuation.resume(throwing: error)
                    }
                }
            }

            browser.start(queue: self.queue)
        }
    }

    private func openTCP(to endpoint: NWEndpoint) async throws {
        let connection = NWConnection(to: endpoint, using: .tcp)
        self.connection = connection

        try await withCheckedThrowingContinuation { continuation in
            let resumed = Mutex(false)
            connection.stateUpdateHandler = { state in
                let result: Result<Void, Error>? =
                    switch state {
                    case .ready:
                        .success(())
                    case .failed(let error):
                        .failure(error)
                    case .cancelled:
                        .failure(CancellationError())
                    default:
                        nil
                    }

                guard let result else { return }

                let shouldResume = resumed.withLock { flag in
                    guard !flag else { return false }
                    flag = true
                    return true
                }

                if shouldResume {
                    continuation.resume(with: result)
                }
            }
        }
    }

    /// send data over the connection
    public func send(_ data: Data) async throws {
        try await ensureConnected()
        guard let connection else { throw POSIXError(.ENOTCONN) }

        try await withCheckedThrowingContinuation {
            (continuation: CheckedContinuation<Void, Error>) in
            connection.send(
                content: data,
                completion: .contentProcessed { error in
                    if let error {
                        continuation.resume(throwing: error)
                    } else {
                        continuation.resume()
                    }
                })
        }
    }
    /// receive data with a maximum length
    public func receive(maxLength: Int = 65536) async throws -> Data {
        try await ensureConnected()
        guard let connection else { throw POSIXError(.ENOTCONN) }

        return try await withCheckedThrowingContinuation { continuation in
            connection.receive(minimumIncompleteLength: 1, maximumLength: maxLength) {
                data, _, isComplete, error in
                if let error {
                    continuation.resume(throwing: error)
                } else if let data, !data.isEmpty {
                    continuation.resume(returning: data)
                } else if isComplete {
                    continuation.resume(throwing: POSIXError(.ECONNRESET))
                } else {
                    continuation.resume(throwing: POSIXError(.EIO))
                }
            }
        }
    }

    /// disconnect from the device
    public func disconnect() {
        connectTask?.cancel()
        connectTask = nil
        connection?.cancel()
        connection = nil
    }

    // internal getters for extensions
    internal func getPairingFile() -> RPPairingFile {
        return self.pairingFile
    }
}
