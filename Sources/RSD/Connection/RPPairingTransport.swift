import Foundation
import Network
import Synchronization
import CryptoKit

internal actor RPPairingTransport {
    private var connection: NWConnection?
    private var connectTask: Task<Void, Error>?
    private let configuration: DeviceConnection.DeviceConnectionConfiguration
    private let queue = DispatchQueue(label: "com.kurishu.swift-rsd.transport")

    internal var sequenceNumber: UInt64 = 0
    
    init(configuration: DeviceConnection.DeviceConnectionConfiguration) {
        self.configuration = configuration
    }
    
    // connections

    func ensureConnected() async throws {
        if connection?.state == .ready { return }

        if let task = connectTask {
            return try await task.value
        }

        let task = Task {
            defer { self.connectTask = nil }
            try await self.connectToPeer()
        }
        self.connectTask = task
        try await task.value
    }

    // Sending data

    /// Sends data and puts it in an envelope automatically
    func send(_ data: Data) async throws {
        let envelope = try Envelope<JSONValue>.createPlainJSON(
            content: data,
            sequenceNumber: sequenceNumber
        )
        try await sendJSON(envelope)
    }

    func send<Request: Codable & Sendable>(_ request: Request) async throws {
        let envelope = try Envelope<Request>.createPlainJSON(
            request: request,
            sequenceNumber: sequenceNumber
        )
        try await sendJSON(envelope)
    }

    func sendEncrypted(_ ciphertext: Data) async throws {
        let envelope = try Envelope<Data>.createEncryptedJSON(
            ciphertext: ciphertext,
            sequenceNumber: sequenceNumber
        )
        try await sendJSON(envelope)
    }

    private func sendJSON(_ json: Data) async throws {
        guard json.count <= Int(UInt16.max) else {
            throw RSDError.invalidState("RPPairing payload exceeds frame limit")
        }
        try await sendPacket(
            RPPairingPacket(length: UInt16(json.count), contents: json)
        )
    }

    // Sends a packet over the connection
    func sendPacket(_ packet: RPPairingPacket) async throws {
        try await ensureConnected()
        guard let connection else { throw POSIXError(.ENOTCONN) }

        guard packet.contents.count == Int(packet.length) else {
            throw RSDError.invalidState(
                "RPPairing packet length does not match contents"
            )
        }

        let frame = packet.serialize()

        try await withCheckedThrowingContinuation {
            (continuation: CheckedContinuation<Void, Error>) in
            connection.send(
                content: frame,
                completion: .contentProcessed { error in
                    if let error {
                        continuation.resume(throwing: error)
                    } else {
                        continuation.resume()
                    }
                })
        }
        sequenceNumber += 1
    }

    // Reciving data

    /// Receives an RPPairingPacket
    func receivePacket() async throws -> RPPairingPacket {
        let header = try await receiveExact(length: Constants.rppairingPacketHeaderMaxLength)
        let length = try RPPairingPacket.lengthFromHeader(header: header)

        let contents = try await receiveExact(length: Int(length))

        return RPPairingPacket(length: length, contents: contents)
    }

    func receivePlainContent() async throws -> Data {
        let packet = try await receivePacket()
        return try Envelope<JSONValue>.decodePlainContent(fromJSON: packet.contents)
    }
    
    // Disconnect
    func disconnect() async throws {
        connectTask?.cancel()
        connectTask = nil
        connection?.cancel()
        connection = nil
    }
    
    // Pair-Verify
    
    func performPairVerify(pairingFile: RPPairingFile) async throws -> SymmetricKey {
        return try await PairVerify.performPairVerify(
            pairingFile: pairingFile,
            onSendHostOptions: { try await self.send($0) },
            onSendPairingData: { try await self.send($0) },
            onReceive: { try await self.receivePlainContent() }
        )
    }
    
    // Private func
    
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
            
            connection.start(queue: self.queue)
        }
    }

    private func connectToPeer() async throws {
        guard let port = NWEndpoint.Port(rawValue: configuration.port) else {
            throw RSDError.invalidState("Invalid port: \(configuration.port)")
        }
        let endpoint = NWEndpoint.hostPort(
            host: NWEndpoint.Host(configuration.host), 
            port: port
        )
        do {
            try await openTCP(to: endpoint)
            return
        } catch {
            connection?.cancel()
            connection = nil
        }
        throw POSIXError(.ECONNREFUSED)
    }
    
    private func receiveExact(length: Int) async throws -> Data {
        guard let connection else { throw POSIXError(.ENOTCONN) }
        var result = Data()
        result.reserveCapacity(length)

        while result.count < length {
            let remaining = length - result.count
            let chunk: Data = try await withCheckedThrowingContinuation {
                (continuation: CheckedContinuation<Data, Error>) in
                connection.receive(minimumIncompleteLength: 1, maximumLength: remaining) {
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
            result.append(chunk)
        }
        return result
    }
}
