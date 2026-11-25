import CryptoKit
import Foundation
import TLV

public func buildPairingDataRequest(tlv8Data: Data, startNewSession: Bool = true) throws -> Data {
    let tlv8B64 = tlv8Data.base64EncodedString()

    return try JSONSerialization.data(withJSONObject: [
        "event": [
            "_0": [
                "pairingData": [
                    "_0": [
                        "data": tlv8B64,
                        "kind": "verifyManualPairing",
                        "startNewSession": startNewSession,
                    ]
                ]
            ]
        ]
    ])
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

func extractPairingDataTLV8(from pairingDataResponse: Data) throws -> [TLV8Item] {
    let tlv8: Data
    do {
        tlv8 = try JSONDecoder().decode(PairingEventKey.self, from: pairingDataResponse)
            .devicePublicKeyTLV8
    } catch {
        throw PairVerifyError.malformedResponse
    }

    let items: [TLV8Item]
    do {
        items = try TLV8.deserialize(input: tlv8)
    } catch {
        throw PairVerifyError.malformedResponse
    }

    if items.contains(where: { $0.type == .errorResponse }) {
        throw PairVerifyError.pairVerifyFailed
    }

    return items
}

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
    let items = try extractPairingDataTLV8(from: pairingDataResponse)
    try validatePairVerifyState(items, expected: 0x02)
    return try extractDevicePublicKey(from: items)
}