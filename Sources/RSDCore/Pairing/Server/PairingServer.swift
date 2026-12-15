// Copyright (c) 2026 IntelRyzen
// SPDX-License-Identifier: MPL-2.0

import Foundation
import CryptoKit
@_spi(Package) import RSDShared
import Network
import TLV
import Mutex

public enum PairingServerError: LocalizedError {
    case invalidPairSetup
    case unexpectedState(expected: UInt8, got: UInt8?)
    case missingPairingData(PairingDataComponentType)
    case missingDeviceInfo(String)
    case wrongPIN
    case deviceError(UInt8)

    public var errorDescription: String? {
        switch self {
        case .invalidPairSetup:
            "The device sent an invalid Pair-Setup handshake."
        case .unexpectedState(let expected, let got):
            "Expected Pair-Setup state \(expected), got \(got.map(String.init) ?? "none")."
        case .missingPairingData(let type):
            "The device did not send \(type)."
        case .missingDeviceInfo(let key):
            "The device info is missing \(key)."
        case .wrongPIN:
            "The device entered the wrong pairing code."
        case .deviceError(let code):
            "The device rejected Pair-Setup with error \(code)."
        }
    }
}

public actor PairingServer {
    private static let origin = "device"
    private static let pairingKind = "setupManualPairing"

    private var listener: PairingServerListener?
    private let hostInfo: HostInfo
    private let pinCallback: @Sendable (Int) async -> ()
    private let pairingCallback: @Sendable (PairedDevice) async -> ()

    /// Creates a listener that handles incoming device pairing requests
    ///
    /// - Parameters:
    ///   - hostInfo: Host identity and pairing capabilities to advertise
    ///   - pinCallback: Called with the generated PIN when PIN pairing is enabled
    ///   - pairingCallback: Called with the paired device after successful pairing
    public init(
        hostInfo: HostInfo,
        pinCallback: @Sendable @escaping (Int) async -> (),
        pairingCallback: @Sendable @escaping (PairedDevice) async -> ()
    ) {
        self.hostInfo = hostInfo
        self.pinCallback = pinCallback
        self.pairingCallback = pairingCallback
    }

    /// Starts listening for incoming pairing connections
    ///
    /// - Throws: If the pairing listener cannot be started
    public func start() async throws {
        if listener == nil {
            listener = PairingServerListener(hostInfo: hostInfo) { [weak self] stream in
                try await self?.performPairSetup(stream)
            }
        }
        try await listener?.start()
    }

    /// Stops listening for incoming pairing connections
    public func stop() async {
        await listener?.stop()
    }

    func performPairSetup(_ stream: any ByteStream) async throws {
        let packetStream = PacketByteStream<RPPairingPacket>(wrapping: stream)

        try await handshake(on: packetStream)

        let pin = hostInfo.allowsPinlessPairing ? 0 : Int.random(in: 0..<1_000_000)
        var session = try PairSetupSession(hostInfo: hostInfo, pin: String(format: "%06d", pin))

        let setupRequest = try await receivePairingData(on: packetStream)
        try validateTLV8State(expected: 0x01, items: setupRequest)

        if !hostInfo.allowsPinlessPairing {
            await pinCallback(pin)
        }
        try await sendPairingData(session.challengeTLV8Payload(), on: packetStream)

        let proofRequest = try await receivePairingData(on: packetStream)
        try validateTLV8State(expected: 0x03, items: proofRequest)

        let proofResponse: [TLV8Item]
        do {
            proofResponse = try session.proofTLV8Payload(
                devicePublicKey: try value(.publicKey, in: proofRequest),
                deviceProof: try value(.proof, in: proofRequest)
            )
        } catch PairingServerError.wrongPIN {
            try? await sendPairingData([
                .init(type: .state, value: Data([0x04])),
                .init(type: .errorResponse, value: Data([0x02]))
            ], on: packetStream)
            throw PairingServerError.wrongPIN
        }
        try await sendPairingData(proofResponse, on: packetStream)

        let exchangeRequest = try await receivePairingData(on: packetStream)
        try validateTLV8State(expected: 0x05, items: exchangeRequest)

        let device = try session.pairedDevice(
            fromEncryptedData: try value(.encryptedData, in: exchangeRequest)
        )
        try await sendPairingData(try session.identityTLV8Payload(), on: packetStream)

        await waitForClose(packetStream)
        await pairingCallback(device)
    }

    private func handshake(on stream: PacketByteStream<RPPairingPacket>) async throws {
        let envelope = try await stream.receivePacket().contents
        let handshake = try JSONDecoder().decode(RPPairingMessage.self, from: try unwrapEnvelope(envelope))

        guard
            case let .request(request) = handshake,
            case let .handshake(handshakeRequest) = request,
            !handshakeRequest.hostOptions.attemptPairVerify
        else {
            throw PairingServerError.invalidPairSetup
        }

        let message = try RPPairingMessage.createHandshakeResponse(
            allowsPinlessPairing: hostInfo.allowsPinlessPairing,
            peerInfo: .init(name: hostInfo.name, model: hostInfo.model)
        )
        try await stream.sendPlain(message, originatedBy: Self.origin)
    }

    private func receivePairingData(on stream: PacketByteStream<RPPairingPacket>) async throws -> [TLV8Item] {
        let packet = try await stream.receivePacket()
        let message = try RPPairingMessage.fromJSON(try unwrapEnvelope(packet.contents))

        guard let items = try message.extractPairingTLV8() else {
            throw PairingServerError.invalidPairSetup
        }

        if let error = items.first(where: { $0.type == .errorResponse })?.value.first {
            throw PairingServerError.deviceError(error)
        }

        return items
    }

    private func sendPairingData(_ items: [TLV8Item], on stream: PacketByteStream<RPPairingPacket>) async throws {
        let message = try RPPairingMessage.createPairingData(
            with: TLV8.serialize(items: items),
            kind: Self.pairingKind,
            startNewSession: false
        )
        try await stream.sendPlain(message, originatedBy: Self.origin)
    }

    private func waitForClose(_ stream: PacketByteStream<RPPairingPacket>) async {
        await withTaskGroup(of: Void.self) { group in
            group.addTask {
                while let data = try? await stream.read(), !data.isEmpty {}
            }
            group.addTask {
                try? await Task.sleep(for: .seconds(2))
                stream.close()
            }
            await group.next()
            group.cancelAll()
        }
    }

    private func value(_ type: PairingDataComponentType, in items: [TLV8Item]) throws -> Data {
        guard let value = TLV8.collect(type, from: items) else {
            throw PairingServerError.missingPairingData(type)
        }
        return value
    }

    private func validateTLV8State(expected: UInt8, items: [TLV8Item]) throws {
        let state = items.first(where: { $0.type == .state })?.value.first
        guard state == expected else {
            throw PairingServerError.unexpectedState(expected: expected, got: state)
        }
    }
}
