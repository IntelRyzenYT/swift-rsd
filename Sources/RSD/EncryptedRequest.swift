import Foundation
import CryptoKit

extension DeviceConnection {
    public func sendEncrypted(_ data: Data) throws {
        guard
            let clientKey: SymmetricKey,
            let serverKey: SymmetricKey
        else {
            return
        }
        var nonceData = Data(count: 12) 
        nonceData.replaceSubrange(0..<8, 
            with: withUnsafeBytes(of: self.encryptedSequenceNumber.littleEndian) { Data($0) }
        )
        
        let nonce = try ChaChaPoly.Nonce(data: nonceData)
        
        let encryptedData = try ChaChaPoly.seal(data, using: clientKey)
        
        // TODO: Rest of sendEncrypted
    }
}