import CryptoKit
import Foundation
import TLV

enum PairingDataRequest: Codable, Sendable {
    case event(PairingData)
    
    enum PairingData: Codable, Sendable {
        case pairingData(PairingDataInfo)
        
        struct PairingDataInfo: Codable, Sendable {
            var data: Data
            var kind: String = "verifyManualPairing"
            var startNewSession: Bool
        }
    }
    
    static func create(tlv8Data: Data, startNewSession: Bool = true) -> PairingDataRequest {
        return .event(.pairingData(.init(data: tlv8Data, startNewSession: startNewSession)))
    }
    
    static func createJSON(tlv8Data: Data, startNewSession: Bool = true) throws -> Data {
        let encoder = JSONEncoder()
        encoder.dataEncodingStrategy = .base64
        return try encoder.encode(create(tlv8Data: tlv8Data, startNewSession: startNewSession))
    }
}


enum PairingDataResponse: Codable, Sendable {
    case event(Event)
    
    enum Event: Codable, Sendable {
        case pairingData(PairingData)
        case pairingRejectedWithError(String)
        
        struct PairingData: Codable, Sendable {
            var data: Data
        }
    }

    static func decode(fromJson jsonData: Data) throws -> PairingDataResponse {
      return try JSONDecoder().decode(PairingDataResponse.self, from: jsonData)
    }

    func tlv8Items() throws -> [TLV8Item] {
        guard case let .event(event) = self else {
            // not sure how this will ever happen lmao
            throw DeviceConnectionError.invalidState("Current state was not event")
        }

        guard case let .pairingData(pairingData) = event else {
            if case let .pairingRejectedWithError(rejection) = event {
                throw PairVerifyError.malformedResponseDetails("the device rejected: \(rejection)")
            } else {
                // some mysteries should remain unsolved
                throw DeviceConnectionError.invalidState("Current event was neither pairingData nor pairingRejectedWithError")
            }
        }
  
        
        return try TLV8.deserialize(input: pairingData.data)
    }
    
    
}


struct PairingEventKey: Decodable {
    let devicePublicKeyTLV8: Data
    enum CodingKeys: String, CodingKey {
        case event, _0, pairingData, data
    }

    init(from decoder: Decoder) throws {
        let root = try decoder.container(keyedBy: CodingKeys.self)
        let event = try root.nestedContainer(keyedBy: CodingKeys.self, forKey: .event)
        let event0 = try event.nestedContainer(keyedBy: CodingKeys.self, forKey: ._0)
        let pairingData = try event0.nestedContainer(keyedBy: CodingKeys.self, forKey: .pairingData)
        let pairing0 = try pairingData.nestedContainer(keyedBy: CodingKeys.self, forKey: ._0)

        self.devicePublicKeyTLV8 = try pairing0.decode(Data.self, forKey: .data)
    }
}

// utility functions

func validatePairVerifyState(_ items: [TLV8Item], expected: UInt8) throws {
    let stateValue = items.first(where: { $0.type == .state })?.value
    guard stateValue == Data([expected]) else {
        let actual = stateValue?.count == 1 ? stateValue?.first : nil
        throw PairVerifyError.unexpectedState(expected: expected, actual: actual)
    }
}

func extractDevicePublicKey(from items: [TLV8Item]) throws
    -> Curve25519.KeyAgreement.PublicKey
{
    guard let publicKey = items.first(where: { $0.type == .publicKey }) else {
        throw PairVerifyError.malformedResponse
    }

    do {
        return try Curve25519.KeyAgreement.PublicKey(rawRepresentation: publicKey.value)
    } catch {
        throw PairVerifyError.malformedResponse
    }
}

public func extractDevicePublicKey(from pairingDataResponse: Data) throws
    -> Curve25519.KeyAgreement.PublicKey
{
    let items = try PairingDataResponse.decode(fromJson: pairingDataResponse).tlv8Items()
    try validatePairVerifyState(items, expected: 0x02)
    return try extractDevicePublicKey(from: items)
}