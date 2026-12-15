// Copyright (c) 2026 IntelRyzen
// SPDX-License-Identifier: MPL-2.0

import Foundation
import CryptoKit
@_spi(Package) import RSDShared
import TLV

actor PairingClient {
    private var isConnecting = false
    
    private let stream: PacketByteStream<RPPairingPacket>
    
    private let pairingFile: RPPairingFile
    
    private var encryptionKey: SymmetricKey?
    private var cryptoSession: PairingCryptoSession?
    
    init(stream: any ByteStream, pairingFile: RPPairingFile) {
        self.pairingFile = pairingFile
        self.stream = PacketByteStream(wrapping: stream)
    }
    
    internal func connect() async throws {
        guard !isConnecting else { throw PairingClientError.alreadyConnecting }
    
        isConnecting = true
        defer { isConnecting = false }
        
        try await self.attemptPairVerify()
        try await self.validatePairing()
    }

    internal func createTCPListener() async throws -> (port: UInt16, psk: SymmetricKey) {
        guard let encryptionKey, let cryptoSession else {
            throw RSDError.invalidState("Pair-Verify must be completed before creating a TCP listener")
        }

        let keyData = encryptionKey.withUnsafeBytes { Data($0) }
        let request = try CreateListenerRequest.createJSON(key: keyData)
        let ciphertext = try cryptoSession.encryptRequest(request)
        try await stream.sendEncrypted(ciphertext)

        let packet = try await stream.receivePacket()
        guard let encryptedResponse = try unwrapEncryptedEnvelope(packet.contents) else {
            throw PairingClientError.badResponse(packet.contents)
        }
        let plaintext = try cryptoSession.decryptResponse(encryptedResponse)
        let responseData = try Self.listenerResponseData(from: plaintext)
        let response = try JSONDecoder().decode(
            CreateListenerResponse.self,
            from: responseData
        )
        let port = response.createListener.port

        return (port, encryptionKey)
    }
    
    @discardableResult
    private func sendRequest(_ data: Data) async throws -> Data? {
        try await stream.sendPlain(data)
        let packet = try await stream.receivePacket()
        let response = try unwrapEnvelope(packet.contents)
        return response
    }
    
    private func attemptPairVerify() async throws {
        let response = try await sendRequest(try RPPairingMessage.createPairVerify())
        guard let response else { throw PairingClientError.badResponse(nil) }
        print(String(data: response, encoding: .utf8) ?? "Bad response")
        _ = try RPPairingMessage.fromJSON(response) // will throw if its an invalid response, but can be safely ignored
    }
    
    private func sendPairingData(tlv8Items: [TLV8Item], startNewSession: Bool = true) async throws -> [TLV8Item] {
        let tlv8Data = TLV8.serialize(items: tlv8Items)
        let requestData = try RPPairingMessage.createPairingData(
            with: tlv8Data,
            startNewSession: startNewSession
        )
        
        guard let responseData = try await sendRequest(requestData) else {
            throw PairingClientError.badResponse(nil)
        }
        
        let message = try RPPairingMessage.fromJSON(responseData)
        guard let tlv8Items = try message.extractPairingTLV8() else {
            throw PairingClientError.badResponse(responseData)
        }
        
        return tlv8Items
    }
    
    private func sendPairVerifyFailed() async throws {
        try await stream.sendPlain(try RPPairingMessage.createPairVerifyFailed())
    }
    
    private func validatePairing() async throws {
        let pairVerifySession = PairVerifySession(pairingFile: self.pairingFile)
        
        let initialPayload = pairVerifySession.initialTLV8Payload()
        let devicePublicKeyTLV8 = try await sendPairingData(tlv8Items: initialPayload)

        guard devicePublicKeyTLV8.first(where: { $0.type == .errorResponse }) == nil else {
            try await sendPairVerifyFailed()
            throw PairingClientError.pairVerifyFailed
        }

        try validateTLV8State(expected: 0x02, items: devicePublicKeyTLV8)
        
        guard let devicePublicKeyData = devicePublicKeyTLV8.first(where: { $0.type == .publicKey })?.value else {
            throw PairingClientError.badResponse(nil)
        }

        let devicePublicKey = try Curve25519.KeyAgreement.PublicKey(rawRepresentation: devicePublicKeyData)
        
        let keyExchange = try pairVerifySession.keyExchangeTLV8Payload(
            devicePublicKey: devicePublicKey
        )
        let verificationTLV8 = try await sendPairingData(
            tlv8Items: keyExchange.tlv8Items,
            startNewSession: false
        )
        
        guard verificationTLV8.first(where: { $0.type == .errorResponse }) == nil else {
            try await sendPairVerifyFailed()
            throw PairingClientError.pairVerifyFailed
        }
        
        try validateTLV8State(expected: 0x04, items: verificationTLV8)
        
        self.encryptionKey = keyExchange.encryptionKey
        self.cryptoSession = PairingCryptoSession(
            encryptionKey: keyExchange.encryptionKey
        )
    }

    private static func listenerResponseData(from plaintext: Data) throws -> Data {
        guard
            let root = try JSONSerialization.jsonObject(with: plaintext) as? [String: Any],
            let response = root["response"] as? [String: Any],
            let payload = response["_1"]
        else {
            throw PairingClientError.badResponse(plaintext)
        }

        if let string = payload as? String {
            return Data(string.utf8)
        }

        return try JSONSerialization.data(
            withJSONObject: payload,
            options: [.fragmentsAllowed]
        )
    }
    
    private func validateTLV8State(expected: UInt8, items: [TLV8Item]) throws {
        guard let state = items.first(where: { $0.type == .state }) else {
            throw PairingClientError.invalidState(expected: expected, got: nil)
        }
        
        guard state.value == Data([expected]) else {
            throw PairingClientError.invalidState(expected: expected, got: state.value.first)
        }
    }
}