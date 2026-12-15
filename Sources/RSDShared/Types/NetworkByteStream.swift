// Copyright (c) 2026 IntelRyzen
// SPDX-License-Identifier: MPL-2.0

import Network
import Foundation
import Mutex

enum NetworkByteStreamError: LocalizedError {
    case invalidPort
    
    var errorDescription: String? {
        switch self {
        case .invalidPort:
            "The provided port was invalid."
        }
    }
}

@_spi(Package) public actor NetworkByteStream: ByteStream, Sendable {
    private let connection: NWConnection
    private let queue: DispatchQueue
    private var connectTask: Task<Void, Error>?
    
    @_spi(Package) public init(connection: NWConnection, queue: DispatchQueue) {
        self.connection = connection
        self.queue = queue
    }
    
    @_spi(Package) public init(endpoint: NWEndpoint, parameters: NWParameters = .tcp, queue: DispatchQueue) {
        self.init(
            connection: NWConnection(to: endpoint, using: parameters),
            queue: queue
        )
    }
    
    @_spi(Package) public init(host: String, port: UInt16, parameters: NWParameters = .tcp,  queue: DispatchQueue) throws {
        guard let port = NWEndpoint.Port(rawValue: port) else {
            throw NetworkByteStreamError.invalidPort
        }
        self.init(endpoint: .hostPort(
            host: NWEndpoint.Host(host), 
            port: port
        ), parameters: parameters, queue: queue)
    }
    
    @_spi(Package) public func ensureConnected() async throws {
        if connection.state == .ready { return }
        
        if let task = connectTask {
            return try await task.value
        }
        
        let task = Task {
            let hasResumed = Mutex(false)
            
            @Sendable func tryResume() -> Bool {
                hasResumed.withLock { flag in
                    guard !flag else { return false }
                    flag = true
                    return true
                }
            }
            
            try await withCheckedThrowingContinuation { continuation in
                

                
                connection.stateUpdateHandler = { state in
                    switch state {
                    case .ready:
                        if tryResume() {
                            continuation.resume()
                        }
                    case .failed(let error):
                        if tryResume() { continuation.resume(throwing: error) }
                    case .cancelled:
                        if tryResume() { continuation.resume(throwing: CancellationError()) }
                    default:
                        break
                    }
                }
                
                self.connection.start(queue: self.queue)
            }
        }
        self.connectTask = task
        
        return try await task.value
    }
    
    @_spi(Package) public func read(maxLength: Int) async throws -> Data? {
        try await ensureConnected()
        
        return try await withCheckedThrowingContinuation { continuation in
            connection.receive(minimumIncompleteLength: 1, maximumLength: maxLength) { data, _, isComplete, error in
                if let data, !data.isEmpty {
                    continuation.resume(returning: data)
                    return
                }
                
                if let error {
                    continuation.resume(throwing: error)
                    return
                }
                
                if isComplete {
                    continuation.resume(returning: nil)
                    return
                }
                
                continuation.resume(returning: nil)
            }
        }
    }
    
    @_spi(Package) public func write(_ data: Data) async throws {
        try await ensureConnected()
        
        try await withCheckedThrowingContinuation { (continuation: CheckedContinuation<Void, Error>) in
            self.connection.send(content: data, completion: .contentProcessed { error in
                if let error {
                    continuation.resume(throwing: error)
                } else {
                    continuation.resume()
                }
            })
        }
    }
    
    private func cancelConnectTask() {
        self.connectTask?.cancel()
        self.connectTask = nil
    }
    
    @_spi(Package) nonisolated public func close() {
        self.connection.cancel()
    }
    
    deinit {
        // dont forget to close it next time boi
        close()
    }
}
