// Copyright (c) 2026 IntelRyzen
// SPDX-License-Identifier: MPL-2.0

import Foundation
import CryptoKit
@_spi(Package) import RSDShared
import Network
import TLV
import Mutex

actor PairingServerListener {
    private let connectionCallback: @Sendable (any ByteStream) async throws -> ()
    private let hostInfo: HostInfo
    private let queue = DispatchQueue(label: "com.intelryzen.pairingserver.listener")
    
    private var listener: NWListener?
    
    private var activeSessionTask: Task<Void, Never>?
    
    init(hostInfo: HostInfo, connectionCallback: @Sendable @escaping (_ stream: any ByteStream) async throws -> ()) {
        self.connectionCallback = connectionCallback
        self.hostInfo = hostInfo
    }
    
     func start() async throws {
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
        
        try await withCheckedThrowingContinuation { (continuation: CheckedContinuation<Void, Error>) in
            listener.stateUpdateHandler = { state in
                let resumeOnce: () -> Bool = {
                    hasResumed.withLock { flag in
                        guard !flag else { return false }
                        flag = true
                        return true
                    }
                }

                switch state {
                case .ready:
                    if resumeOnce() {
                        print("PairingServer started.")
                        print("Listening on: \(listener.port?.rawValue ?? 0)")
                        continuation.resume()
                    }
                case .failed(let error):
                    if resumeOnce() { continuation.resume(throwing: error) }
                case .cancelled:
                    if resumeOnce() { continuation.resume(throwing: CancellationError()) }
                default:
                    break
                }
            }
            
            listener.start(queue: queue)
        }
    }
    
    func stop() {
        listener?.newConnectionHandler = nil
        listener?.cancel()
        listener = nil
        activeSessionTask?.cancel()
        activeSessionTask = nil
    }
    
    private func acceptConnection(_ stream: any ByteStream) {
        guard listener != nil else {
            stream.close()
            return
        }
        print("Accepting connection...")
        activeSessionTask?.cancel()
        
        activeSessionTask = Task { [connectionCallback] in
            await withTaskCancellationHandler {
                defer { stream.close() }
                
                do {
                    try await connectionCallback(stream)
                } catch {
                    print(error)
                }
            } onCancel: {
                stream.close()
            }
        }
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
