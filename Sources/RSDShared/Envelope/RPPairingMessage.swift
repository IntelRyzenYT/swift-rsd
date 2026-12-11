import Foundation
import TLV

@_spi(Package) public enum RPPairingMessage: Codable {
    case event(Event)
    case request(Request)
    case response(Response)
    
    @_spi(Package) public func toJSON() throws -> Data {
        let encoder = JSONEncoder()
        encoder.dataEncodingStrategy = .base64
        
        return try encoder.encode(self)
    }
    
    @_spi(Package) public func extractPairingTLV8() throws -> [TLV8Item]? {
        guard case .event(.pairingData(let payload)) = self else {
            return nil
        }
        return try TLV8.deserialize(input: payload.data)
    }
    
    @_spi(Package) public static func createPairVerify() throws -> Data {
        return try self.request(
            .handshake((
                .init(
                    hostOptions: .init(attemptPairVerify: true), 
                    wireProtocolVersion: RSDConstants.wireProtocolVersion
                )
            ))
        ).toJSON()
    }
    
    @_spi(Package) public static func createPairingData(with tlv8Data: Data, startNewSession: Bool) throws -> Data {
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
    
    @_spi(Package) public static func create(with tlv8Data: Data, startNewSession: Bool) throws -> Data {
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
    
    @_spi(Package) public static func createPairVerifyFailed() throws -> Data {
        return try self.event(.pairVerifyFailed()).toJSON()
    }
    
    @_spi(Package) public static func fromJSON(_ data: Data) throws -> RPPairingMessage {
        let decoder = JSONDecoder()
        decoder.dataDecodingStrategy = .base64
        return try decoder.decode(RPPairingMessage.self, from: data)
    }
}

@_spi(Package) public enum Request: Codable {
    case handshake(HandshakeRequest)
    
    @_spi(Package) public struct HandshakeRequest: Codable {
        let hostOptions: HostOptions
        let wireProtocolVersion: Int
        
        struct HostOptions: Codable {
            let attemptPairVerify: Bool
        }
    }
}


@_spi(Package) public enum Event: Codable {
    case pairingData(PairingData)
    case pairVerifyFailed(EmptyPayload = EmptyPayload())
    
    @_spi(Package) public struct PairingData: Codable {
        let data: Data
        let kind: String
        let startNewSession: Bool?
    }
}

@_spi(Package) public enum Response: Codable {
    case handshake(HandshakeResponse) 
    
    @_spi(Package) public struct HandshakeResponse: Codable {
        var status: String
        
        enum CodingKeys: String, CodingKey {
            case status = "_1"
        }
    }
}

@_spi(Package) public struct EmptyPayload: Codable {
    @_spi(Package) public init() {}
}