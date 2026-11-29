import Foundation
import Network
import CryptoKit
import TLV
import RSDShared

enum PairVerify {
    static func performPairVerify(
        pairingFile: RPPairingFile,
        onSendHostOptions sendHostOptions: @escaping (HostOptionsRequest) async throws -> (),
        onSendPairingData sendPairingData: @escaping (PairingDataRequest) async throws -> (),
        onReceive receive: @escaping () async throws -> Data
    ) async throws -> SymmetricKey {
        try await sendHostOptions(HostOptionsRequest.create())
        _ = try await receive()
        
        let xPrivateKey = Curve25519.KeyAgreement.PrivateKey()
        let xPublicKey = xPrivateKey.publicKey

        let publicKeyTLV8 = TLV8.serialize(items: [
            TLV8Item(type: .state, value: Data([0x01])),
            TLV8Item(type: .publicKey, value: xPublicKey.rawRepresentation),
        ])

        let initialPairingDataRequest = PairingDataRequest.create(tlv8Data: publicKeyTLV8)
        try await sendPairingData(initialPairingDataRequest)

        let pairingDataResponse = try await receive()
        let devicePublicKey = try extractDevicePublicKey(from: pairingDataResponse)
        
        let sharedSecret = try xPrivateKey.sharedSecretFromKeyAgreement(with: devicePublicKey)
        
        let pairVerifyEncryptionKey = sharedSecret.hkdfDerivedSymmetricKey(
            using: SHA512.self,
            salt: Data("Pair-Verify-Encrypt-Salt".utf8),
            sharedInfo: Data("Pair-Verify-Encrypt-Info".utf8),
            outputByteCount: 32
        )
        let encryptionKey = SymmetricKey(
            data: sharedSecret.withUnsafeBytes { Data($0) }
        )
        let identifierBytes = Data(pairingFile.identifier.utf8)

        let edSigningKey: Curve25519.Signing.PrivateKey
        do {
            edSigningKey = try Curve25519.Signing.PrivateKey(rawRepresentation: pairingFile.privateKey)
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

        let nonce = try ChaChaPoly.Nonce(data: RSDConstants.pvMsg03Nonce)
        let sealedBox = try ChaChaPoly.seal(
            innerTLV8,
            using: pairVerifyEncryptionKey,
            nonce: nonce
        )
        let ciphertext = sealedBox.ciphertext + sealedBox.tag

        let outerTLV8 = TLV8.serialize(items: [
            TLV8Item(type: .state, value: Data([0x03])),
            TLV8Item(type: .encryptedData, value: ciphertext)
        ])

        let secondPairingDataRequest = PairingDataRequest.create(
            tlv8Data: outerTLV8,
            startNewSession: false
        )
        try await sendPairingData(secondPairingDataRequest)

        let verificationResult = try await receive()
        let verificationItems = try PairingDataResponse.decode(fromJson: verificationResult).tlv8Items()
        
        try validatePairVerifyState(verificationItems, expected: 0x04)
        
        return encryptionKey
    }
}