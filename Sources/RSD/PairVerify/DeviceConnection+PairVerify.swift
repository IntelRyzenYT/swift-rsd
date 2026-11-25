import CryptoKit
import Foundation
import TLV

extension DeviceConnection {
    public func performPairVerify() async throws {
        do {
            try await performPairVerifyExchange()
        } catch PairVerifyError.pairVerifyFailed {
            try await send(buildPairVerifyFailedEvent())
            throw PairVerifyError.pairVerifyFailed
        }
    }

    private func performPairVerifyExchange() async throws {
        let hostOptionsRequest = try buildHostOptionsRequest()
        try await send(hostOptionsRequest)
        _ = try await receive() //discard unneeded response

        let xPrivateKey = Curve25519.KeyAgreement.PrivateKey()
        let xPublicKey = xPrivateKey.publicKey

        let publicKeyTLV8 = TLV8.serialize(items: [
            TLV8Item(type: .state, value: Data([0x01])),
            TLV8Item(type: .publicKey, value: xPublicKey.rawRepresentation),
        ])

        let pairingDataRequest = try buildPairingDataRequest(tlv8Data: publicKeyTLV8)
        try await send(pairingDataRequest)

        let pairingDataResponse = try await receive()
        let pairingDataItems = try extractPairingDataTLV8(from: pairingDataResponse)
        try validatePairVerifyState(pairingDataItems, expected: 0x02)
        let devicePublicKey = try extractDevicePublicKey(from: pairingDataItems)

        let sharedSecret = try xPrivateKey.sharedSecretFromKeyAgreement(with: devicePublicKey)

        self.encryptionKey = sharedSecret.hkdfDerivedSymmetricKey(
            using: SHA512.self,
            salt: Data("Pair-Verify-Encrypt-Salt".utf8),
            sharedInfo: Data("Pair-Verify-Encrypt-Info".utf8),
            outputByteCount: 32
        )

        let pairingFile = self.getPairingFile()
        let identifierBytes = Data(pairingFile.identifier.utf8)

        guard let edPrivateKeyBytes = Data(base64Encoded: pairingFile.privateKey) else {
            throw PairVerifyError.invalidPairingFile
        }

        let edSigningKey: Curve25519.Signing.PrivateKey
        do {
            edSigningKey = try Curve25519.Signing.PrivateKey(rawRepresentation: edPrivateKeyBytes)
        } catch {
            throw PairVerifyError.invalidPairingFile
        }

        var signBuffer = Data()
        signBuffer.append(xPublicKey.rawRepresentation)
        signBuffer.append(identifierBytes)
        signBuffer.append(devicePublicKey.rawRepresentation)

        let signature = try edSigningKey.signature(for: signBuffer)

        let innerTLV8 = TLV8.serialize(items: [
            TLV8Item(type: .identifier, value: identifierBytes),
            TLV8Item(type: .signature, value: signature)
        ])

        let nonce = try ChaChaPoly.Nonce(data: Constants.pvMsg03Nonce)
        let sealedBox = try ChaChaPoly.seal(innerTLV8, using: self.encryptionKey!, nonce: nonce)

        let outerTLV8 = TLV8.serialize(items: [
            TLV8Item(type: .state, value: Data([0x03])),
            TLV8Item(type: .encryptedData, value: sealedBox.ciphertext)
        ])

        let secondPairingDataRequest = try buildPairingDataRequest(
            tlv8Data: outerTLV8,
            startNewSession: false
        )
        try await send(secondPairingDataRequest)

        let verificationResult = try await receive()
        let verificationItems = try extractPairingDataTLV8(from: verificationResult)
        try validatePairVerifyState(verificationItems, expected: 0x04)
    }

}
