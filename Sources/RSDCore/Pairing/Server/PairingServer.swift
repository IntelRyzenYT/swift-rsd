import Foundation
import CryptoKit
@_spi(Package) import RSDShared
import Network
import TLV
import Mutex

public actor PairingServer {
    private let pinCallback: @Sendable (Int) async -> ()
    private let hostInfo: HostInfo
    private let queue = DispatchQueue(label: "com.intelryzen.pairingserver.listener")
    
    private var listener: NWListener?
    
    private var activeSessionTask: Task<Void, Never>?
    
    public init(hostInfo: HostInfo, pinCallback: @Sendable @escaping (Int) async -> ()) {
        self.pinCallback = pinCallback
        self.hostInfo = hostInfo
    }
    
    public func start() async throws {
        stop()
        
        let listener = try NWListener(using: .tcp)
        self.listener = listener
        
        listener.service = NWListener.Service(
            name: hostInfo.identifier,
            type: RSDConstants.ServiceTypes.pairableHostServiceType,
            domain: nil,
            txtRecord: buildTXTRecord()
        )
        
        let queue = self.queue
        listener.newConnectionHandler = { [weak self] connection in
            let stream = NetworkByteStream(connection: connection, queue: queue)
            Task {
                await self?.acceptConnection(stream)
            }
        }
        
        let hasResumed = Mutex(false)
        
        try await withCheckedThrowingContinuation { continuation in
            let shouldContinue = hasResumed.withLock { flag in
                guard !flag else { return false }
                flag = true
                return true
            }
            
            listener.stateUpdateHandler = { state in
                switch state {
                case .ready:
                    if shouldContinue { continuation.resume() }
                case .failed(let error):
                    if shouldContinue { continuation.resume(throwing: error) }
                case .cancelled:
                    if shouldContinue { continuation.resume(throwing: CancellationError()) }
                default:
                    break
                }
            }
        }
    }
    
    public func stop() {
        listener?.cancel()
        listener = nil
    }
    
    private func acceptConnection(_ stream: ByteStream) {
        activeSessionTask?.cancel()
        
        activeSessionTask = Task {
            defer { stream.close() }
            
            do {
                try await performPairSetup(on: stream)
            } catch {
                print(error)
            }
        }
    }
    
    private func performPairSetup(on stream: any ByteStream) async throws {
        print(try await stream.read(maxLength: 65535))
    }
    
    private func buildTXTRecord() -> NWTXTRecord {
        return NWTXTRecord([
            "name": hostInfo.name,
            "identifier": hostInfo.identifier,
            "authTag": hostInfo.authTag.base64EncodedString(),
            "model": hostInfo.model,
            "flags": "1",
            "ver": "\(hostInfo.wireProtocolVersion)",
            "minVer": "17"
        ])
    }
}
