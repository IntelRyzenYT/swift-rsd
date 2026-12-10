import Foundation
import TLV

package enum RPPairingMessage: Codable {
    case event(Event)
    case request(Request)
    case response(Response)
    
    package func toJSON() throws -> Data {
        let encoder = JSONEncoder()
        encoder.dataEncodingStrategy = .base64
        
        return try encoder.encode(self)
    }
    
    package func extractPairingTLV8() throws -> [TLV8Item]? {
        guard case .event(.pairingData(let payload)) = self else {
            return nil
        }
        return try TLV8.deserialize(input: payload.data)
    }
    
    package static func createPairVerify() throws -> Data {
        return try self.request(
            .handshake((
                .init(
                    hostOptions: .init(attemptPairVerify: true), 
                    wireProtocolVersion: RSDConstants.wireProtocolVersion
                )
            ))
        ).toJSON()
    }
    
    package static func createPairingData(with tlv8Data: Data, startNewSession: Bool) throws -> Data {
        return try self.event(
            .pairingData((
                .init(
                    data: tlv8Data, 
                    kind: "verifyManualPairing", 
                    startNewSession: startNewSession
                )
            ))
        ).toJSON()
    }
    
    package static func create(with tlv8Data: Data, startNewSession: Bool) throws -> Data {
        return try self.event(
            .pairingData((
                .init(
                    data: tlv8Data, 
                    kind: "verifyManualPairing", 
                    startNewSession: startNewSession
                )
            ))
        ).toJSON()
    }
    
    package static func createPairVerifyFailed() throws -> Data {
        return try self.event(.pairVerifyFailed()).toJSON()
    }
    
    package static func fromJSON(_ data: Data) throws -> RPPairingMessage {
        let decoder = JSONDecoder()
        decoder.dataDecodingStrategy = .base64
        return try decoder.decode(RPPairingMessage.self, from: data)
    }
}

package enum Request: Codable {
    case handshake(HandshakeRequest)
    
    package struct HandshakeRequest: Codable {
        let hostOptions: HostOptions
        let wireProtocolVersion: Int
        
        struct HostOptions: Codable {
            let attemptPairVerify: Bool
        }
    }
}


package enum Event: Codable {
    case pairingData(PairingData)
    case pairVerifyFailed(EmptyPayload = EmptyPayload())
    
    package struct PairingData: Codable {
        let data: Data
        let kind: String
        let startNewSession: Bool?
    }
}

package enum Response: Codable {
    case handshake(HandshakeResponse) 
    
    package struct HandshakeResponse: Codable {
        var status: String
        
        enum CodingKeys: String, CodingKey {
            case status = "_1"
        }
    }
}

package struct EmptyPayload: Codable {}