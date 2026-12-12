import Foundation
import TLV

@_spi(Package) public enum RPPairingMessage: Codable {
    case event(Event)
    case request(Request)
    case response(Response)

    private enum CodingKeys: String, CodingKey {
        case event
        case request
        case response
    }

    private enum AssociatedValueKeys: String, CodingKey {
        case _0
    }

    @_spi(Package) public init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)

        if container.contains(.event) {
            let nested = try container.nestedContainer(keyedBy: AssociatedValueKeys.self, forKey: .event)
            self = .event(try nested.decode(Event.self, forKey: ._0))
        } else if container.contains(.request) {
            let nested = try container.nestedContainer(keyedBy: AssociatedValueKeys.self, forKey: .request)
            self = .request(try nested.decode(Request.self, forKey: ._0))
        } else if container.contains(.response) {
            self = .response(try Response(from: container.superDecoder(forKey: .response)))
        } else {
            throw DecodingError.dataCorrupted(
                DecodingError.Context(
                    codingPath: decoder.codingPath,
                    debugDescription: "Invalid RPPairingMessage key"
                )
            )
        }
    }

    @_spi(Package) public func encode(to encoder: Encoder) throws {
        var container = encoder.container(keyedBy: CodingKeys.self)

        switch self {
        case .event(let event):
            var nested = container.nestedContainer(keyedBy: AssociatedValueKeys.self, forKey: .event)
            try nested.encode(event, forKey: ._0)
        case .request(let request):
            var nested = container.nestedContainer(keyedBy: AssociatedValueKeys.self, forKey: .request)
            try nested.encode(request, forKey: ._0)
        case .response(let response):
            try response.encode(to: container.superEncoder(forKey: .response))
        }
    }
    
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