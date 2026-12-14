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
    
    private enum CodingKeys: String, CodingKey {
        case event
        case request
        case response
    }
    
    private enum PayloadKeys: String, CodingKey {
        case payload = "_0"
    }
    
    @_spi(Package) public init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        
        if container.contains(.response) {
            self = .response(try container.decode(Response.self, forKey: .response))
        } else if container.contains(.request) {
            let payload = try container.nestedContainer(keyedBy: PayloadKeys.self, forKey: .request)
            self = .request(try payload.decode(Request.self, forKey: .payload))
        } else {
            let payload = try container.nestedContainer(keyedBy: PayloadKeys.self, forKey: .event)
            self = .event(try payload.decode(Event.self, forKey: .payload))
        }
    }
    
    @_spi(Package) public func encode(to encoder: Encoder) throws {
        var container = encoder.container(keyedBy: CodingKeys.self)
        
        switch self {
        case .response(let response):
            try container.encode(response, forKey: .response)
        case .request(let request):
            var payload = container.nestedContainer(keyedBy: PayloadKeys.self, forKey: .request)
            try payload.encode(request, forKey: .payload)
        case .event(let event):
            var payload = container.nestedContainer(keyedBy: PayloadKeys.self, forKey: .event)
            try payload.encode(event, forKey: .payload)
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
    
    @_spi(Package) public static func createPairingData(
        with tlv8Data: Data,
        kind: String = "verifyManualPairing",
        startNewSession: Bool
    ) throws -> Data {
        return try self.event(
            .pairingData((
                .init(
                    data: tlv8Data, 
                    kind: kind, 
                    startNewSession: startNewSession
                )
            ))
        ).toJSON()
    }
    
    @_spi(Package) public static func createHandshakeResponse(
            forRequestIdentifier: Int = 0,
            allowsPinlessPairing: Bool = true,
            peerInfo: Response.HandshakeResponse.PeerDeviceInfo
        ) throws -> Data {
            let payload = Response.HandshakeResponse.HandshakePayload(
                deviceOptions: .init(allowsPinlessPairing: allowsPinlessPairing),
                peerDeviceInfo: peerInfo
            )
            
            return try self.response(
                .handshake(.init(forRequestIdentifier: forRequestIdentifier, payload: payload))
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
        @_spi(Package) public let hostOptions: HostOptions
        @_spi(Package) public  let wireProtocolVersion: Int
        
        @_spi(Package) public struct HostOptions: Codable {
            @_spi(Package) public let attemptPairVerify: Bool
        }
    }
}


@_spi(Package) public enum Event: Codable {
    case pairingData(PairingData)
    case pairVerifyFailed(EmptyPayload = EmptyPayload())
    
    @_spi(Package) public struct PairingData: Codable {
        @_spi(Package) public let data: Data
        @_spi(Package) public let kind: String
        @_spi(Package) public let startNewSession: Bool?
    }
}

@_spi(Package) public enum Response: Codable {
    case handshake(HandshakeResponse)
    
    @_spi(Package) public init(from decoder: Decoder) throws {
        self = .handshake(try HandshakeResponse(from: decoder))
    }
    
    @_spi(Package) public func encode(to encoder: Encoder) throws {
        switch self {
        case .handshake(let response):
            try response.encode(to: encoder)
        }
    }
    
    @_spi(Package) public struct HandshakeResponse: Codable {
        @_spi(Package) public var forRequestIdentifier: Int
        @_spi(Package) public var status: Handshake
        
        enum CodingKeys: String, CodingKey {
            case forRequestIdentifier
            case status = "_1"
        }
        
        @_spi(Package) public init(forRequestIdentifier: Int = 0, payload: HandshakePayload) {
            self.forRequestIdentifier = forRequestIdentifier
            self.status = .handshake(payload)
        }
        
        @_spi(Package) public enum Handshake: Codable {
            case handshake(HandshakePayload)
        }
        
        @_spi(Package) public struct HandshakePayload: Codable {
            @_spi(Package) public var wireProtocolVersion: Int
            @_spi(Package) public var minimumSupportedWireProtocolVersion: Int
            @_spi(Package) public var deviceOptions: DeviceOptions
            @_spi(Package) public var peerDeviceInfo: PeerDeviceInfo
            
            @_spi(Package) public init(
                wireProtocolVersion: Int = 26,
                minimumSupportedWireProtocolVersion: Int = 8,
                deviceOptions: DeviceOptions,
                peerDeviceInfo: PeerDeviceInfo
            ) {
                self.wireProtocolVersion = wireProtocolVersion
                self.minimumSupportedWireProtocolVersion = minimumSupportedWireProtocolVersion
                self.deviceOptions = deviceOptions
                self.peerDeviceInfo = peerDeviceInfo
            }
        }
        
        @_spi(Package) public struct DeviceOptions: Codable {
            @_spi(Package) public var allowsPairSetup: Bool
            @_spi(Package) public var allowsPinlessPairing: Bool
            @_spi(Package) public var allowsIncomingTunnelConnections: Bool
            @_spi(Package) public var allowsUpgradeOfLockdownPairings: Bool
            @_spi(Package) public var allowsSharingSensitiveInfo: Bool
            
            @_spi(Package) public init(
                allowsPairSetup: Bool = true,
                allowsPinlessPairing: Bool = true,
                allowsIncomingTunnelConnections: Bool = false,
                allowsUpgradeOfLockdownPairings: Bool = false,
                allowsSharingSensitiveInfo: Bool = false
            ) {
                self.allowsPairSetup = allowsPairSetup
                self.allowsPinlessPairing = allowsPinlessPairing
                self.allowsIncomingTunnelConnections = allowsIncomingTunnelConnections
                self.allowsUpgradeOfLockdownPairings = allowsUpgradeOfLockdownPairings
                self.allowsSharingSensitiveInfo = allowsSharingSensitiveInfo
            }
        }
        
        @_spi(Package) public struct PeerDeviceInfo: Codable {
            @_spi(Package) public var udid: String
            @_spi(Package) public var deviceKVSIncludesSensitiveInfo: Bool
            @_spi(Package) public var identifier: String
            @_spi(Package) public var name: String
            @_spi(Package) public var model: String
            
            @_spi(Package) public init(
                udid: String = "",
                deviceKVSIncludesSensitiveInfo: Bool = false,
                identifier: String = "",
                name: String,
                model: String
            ) {
                self.udid = udid
                self.deviceKVSIncludesSensitiveInfo = deviceKVSIncludesSensitiveInfo
                self.identifier = identifier
                self.name = name
                self.model = model
            }
        }
    }
}

@_spi(Package) public struct EmptyPayload: Codable {
    @_spi(Package) public init() {}
}
