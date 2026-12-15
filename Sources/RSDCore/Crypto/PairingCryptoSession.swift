// Copyright (c) 2026 IntelRyzen
// SPDX-License-Identifier: MPL-2.0

import Foundation
import CryptoKit
import Mutex
import Network

@_spi(Package) import RSDShared

final class PairingCryptoSession: Sendable {
    private let clientKey: SymmetricKey
    private let serverKey: SymmetricKey
    private let encryptedSequenceNumber: Mutex<UInt64> = Mutex(0)
    
    init(encryptionKey: SymmetricKey) {
        self.clientKey = HKDF<SHA512>.deriveKey(
            inputKeyMaterial: encryptionKey,
            info: RSDConstants.clientKeySharedInfo,
            outputByteCount: 32
        )
        
        self.serverKey = HKDF<SHA512>.deriveKey(
            inputKeyMaterial: encryptionKey,
            info: RSDConstants.serverKeySharedInfo,
            outputByteCount: 32
        )
        
    }
    
    func encryptRequest(_ data: Data) throws -> Data {
        return try self.encryptedSequenceNumber.withLock { encryptedSequenceNumber in
            var nonceData = Data(count: 12) 
            var littleEndianSequenceNumber = encryptedSequenceNumber.littleEndian
            nonceData.replaceSubrange(0..<8, 
                with: withUnsafeBytes(of: &littleEndianSequenceNumber) { Data($0) }
            )
            let nonce = try ChaChaPoly.Nonce(data: nonceData)
            
            let sealedBox = try ChaChaPoly.seal(data, using: clientKey, nonce: nonce)
            
            return sealedBox.ciphertext + sealedBox.tag
        }
    }
    
    func decryptResponse(_ ciphertextData: Data) throws -> Data {
        return try self.encryptedSequenceNumber.withLock { encryptedSequenceNumber in
            var nonceData = Data(count: 12) 
            var littleEndianSequenceNumber = encryptedSequenceNumber.littleEndian
            nonceData.replaceSubrange(0..<8, 
                with: withUnsafeBytes(of: &littleEndianSequenceNumber) { Data($0) }
            )
            let nonce = try ChaChaPoly.Nonce(data: nonceData)
            
            let ciphertext = ciphertextData.dropLast(16)
            let tag = ciphertextData.suffix(16)

            let sealedBox = try ChaChaPoly.SealedBox(
                nonce: nonce,
                ciphertext: ciphertext,
                tag: tag
            )
            let plaintext = try ChaChaPoly.open(sealedBox, using: serverKey)
            encryptedSequenceNumber += 1
            return plaintext
        }
    }
}
