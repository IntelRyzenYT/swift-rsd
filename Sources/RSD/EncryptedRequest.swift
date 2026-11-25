import Foundation
import CryptoKit

extension DeviceConnection {
    /// send encrypted over the socket
    public func sendEncryptedRequest(_ data: Data) async throws -> String {
        let ciphertext = try await withUnwrappedCryptoSession {
            try $0.encryptRequest(data)
        }
        try await sendEncryptedMessage(ciphertext)
        return try await receiveEncryptedResponse()
    }
    
    /// receive encrypted over the socket
    public func receiveEncryptedResponse() async throws -> String {
        let response = try await receivePacket()
        let ciphertextData = try Envelope<Data>.decodeEncryptedContent(fromJSON: response.contents)
        
        guard ciphertextData.count >= 16 else {
            throw DeviceConnectionError.invalidState("ciphertext too short")
        }
        
        let decrypted = try await self.withUnwrappedCryptoSession { cryptoSession in
            try cryptoSession.decryptResponse(ciphertextData)
        }
        
        guard let decryptedJsonObject = try JSONSerialization.jsonObject(with: decrypted) as? [String: Any],
              let innerResponse = decryptedJsonObject["response"] as? [String: Any],
              let finalContents = innerResponse["_1"] else {
            throw DeviceConnectionError.invalidState("failed to parse decrypted response body")
        }

        if let string = finalContents as? String {
            return string
        }
        let responseData = try JSONSerialization.data(
            withJSONObject: finalContents,
            options: [.fragmentsAllowed]
        )
        return String(decoding: responseData, as: UTF8.self)
    }
}