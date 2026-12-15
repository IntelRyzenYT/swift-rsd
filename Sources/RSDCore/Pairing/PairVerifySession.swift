// Copyright (c) 2026 IntelRyzen
// SPDX-License-Identifier: MPL-2.0

import Foundation
import TLV
import CryptoKit
@_spi(Package) import RSDShared

struct PairVerifySession: Sendable {
    private let pairingFile: RPPairingFile
    private let ephemeralPrivateKey: Curve25519.KeyAgreement.PrivateKey
    
    init(pairingFile: RPPairingFile) {
        self.pairingFile = pairingFile
        self.ephemeralPrivateKey = .init()
    }    

    func initialTLV8Payload() -> [TLV8Item] {
        return [
            .init(type: .state, value: Data([0x01])),
            .init(type: .publicKey, value: ephemeralPrivateKey.publicKey.rawRepresentation)
        ]
    }
    
    func keyExchangeTLV8Payload(devicePublicKey: Curve25519.KeyAgreement.PublicKey) throws -> (tlv8Items: [TLV8Item], encryptionKey: SymmetricKey) {
        let sharedSecret = try ephemeralPrivateKey.sharedSecretFromKeyAgreement(with: devicePublicKey)
        let encryptionKey = SymmetricKey(
            data: sharedSecret.withUnsafeBytes { Data($0) }
        )

        let pairVerifyKey = sharedSecret.hkdfDerivedSymmetricKey(
            using: SHA512.self, 
            salt: Data("Pair-Verify-Encrypt-Salt".utf8), 
            sharedInfo: Data("Pair-Verify-Encrypt-Info".utf8), 
            outputByteCount: 32
        )

        var signBuffer = Data()
        signBuffer.append(ephemeralPrivateKey.publicKey.rawRepresentation)
        let identifier = Data(pairingFile.identifier.utf8)
        signBuffer.append(identifier)
        signBuffer.append(devicePublicKey.rawRepresentation)

        let signingKey = try Curve25519.Signing.PrivateKey(rawRepresentation: pairingFile.privateKey)
        let signature = try signingKey.signature(for: signBuffer)

        let innerTLV8 = TLV8.serialize(items: [
            .init(type: .identifier, value: identifier),
            .init(type: .signature, value: signature)
        ])
        let nonce = try ChaChaPoly.Nonce(data: RSDConstants.pvMsg03Nonce)
        let sealedBox =  try ChaChaPoly.seal(innerTLV8, using: pairVerifyKey, nonce: nonce)
        
        return ([
            .init(type: .state, value: Data([0x03])),
            .init(type: .encryptedData, value: sealedBox.ciphertext + sealedBox.tag)
        ], encryptionKey)
    }
}