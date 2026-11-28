
import Foundation
import Network
import Mutex
import CryptoKit

import RSDShared

internal actor RPPairingTransport {
    private var connection: NWConnection?
    private var connectTask: Task<Void, Error>?
    private let configuration: DeviceConnection.DeviceConnectionConfiguration
    private let queue = DispatchQueue(label: "com.intelryzen.swift-rsd.transport")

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

    // raw

    /// sends raw bytes without applying any protocol framing.
    func sendRaw(_ data: Data) async throws {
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
                }
            )
        }
    }

    /// receives up to maximumLength raw bytes
    func receiveRaw(maximumLength: Int = 65536) async throws -> Data {
        try await ensureConnected()
        guard let connection else { throw POSIXError(.ENOTCONN) }

        return try await withCheckedThrowingContinuation {
            (continuation: CheckedContinuation<Data, Error>) in

            connection.receive(
                minimumIncompleteLength: 1,
                maximumLength: maximumLength
            ) { data, _, isComplete, error in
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

    /// receives exactly the requested number of bytes
    func receiveRawExact(length: Int) async throws -> Data {
        var result = Data()
        result.reserveCapacity(length)

        while result.count < length {
            let remaining = length - result.count
            let chunk = try await receiveRaw(maximumLength: remaining)
            result.append(chunk)
        }

        return result
    }

    // rppairing

    /// sends data and puts it in an envelope automatically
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

    /// sends an RPPairing packet.
    func sendPacket(_ packet: RPPairingPacket) async throws {
        try await ensureConnected()

        guard packet.contents.count == Int(packet.length) else {
            throw RSDError.invalidState(
                "RPPairing packet length does not match contents"
            )
        }

        try await sendRaw(packet.serialize())
        sequenceNumber += 1
    }

    /// receives an RPPairing packet.
    func receivePacket() async throws -> RPPairingPacket {
        let header = try await receiveRawExact(
            length: RSDConstants.rppairingPacketHeaderMaxLength
        )

        let length = try RPPairingPacket.lengthFromHeader(header: header)

        let contents = try await receiveRawExact(length: Int(length))

        return RPPairingPacket(length: length, contents: contents)
    }

    func receivePlainContent() async throws -> Data {
        let packet = try await receivePacket()

        return try Envelope<JSONValue>.decodePlainContent(
            fromJSON: packet.contents
        )
    }

    // MARK: - Disconnect

    func disconnect() async throws {
        connectTask?.cancel()
        connectTask = nil

        connection?.cancel()
        connection = nil
    }

    // MARK: - Pair-Verify

    func performPairVerify(pairingFile: RPPairingFile) async throws -> SymmetricKey {
        try await PairVerify.performPairVerify(
            pairingFile: pairingFile,
            onSendHostOptions: { try await self.send($0) },
            onSendPairingData: { try await self.send($0) },
            onReceive: { try await self.receivePlainContent() }
        )
    }

    // MARK: - Private Connection Setup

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
        } catch {
            connection?.cancel()
            connection = nil
            throw POSIXError(.ECONNREFUSED)
        }
    }
}
