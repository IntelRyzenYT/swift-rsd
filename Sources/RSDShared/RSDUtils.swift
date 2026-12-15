// Copyright (c) 2026 IntelRyzen
// SPDX-License-Identifier: MPL-2.0

import Foundation
import SwiftyJSON

@_spi(Package) public func wrapInEnvelope(
    _ data: Data, 
    sequenceNumber: Int, 
    originatedBy origin: String = "host"
) throws -> Data {
    try JSONSerialization.data(withJSONObject: [
        "message": [
            "plain": [
                "_0": JSONSerialization.jsonObject(with: data)
            ]
        ],
        "originatedBy": origin,
        "sequenceNumber": sequenceNumber
    ])
}

@_spi(Package) public func wrapInEnvelope(
    _ json: JSON, 
    sequenceNumber: Int, 
    originatedBy origin: String = "host"
) throws -> JSON {
    JSON([
        "message": [
            "plain": [
                "_0": json
            ]
        ],
        "originatedBy": origin,
        "sequenceNumber": sequenceNumber
    ])
}

@_spi(Package) public func wrapInEncryptedEnvelope(
    _ ciphertext: Data, 
    sequenceNumber: Int, 
    originatedBy origin: String = "host"
) throws -> Data {
    try JSONSerialization.data(withJSONObject: [
        "message": [
            "streamEncrypted": [
                "_0": ciphertext.base64EncodedString()
            ]
        ],
        "originatedBy": origin,
        "sequenceNumber": sequenceNumber
    ])
}

@_spi(Package) public func unwrapEnvelope(_ json: JSON) -> JSON {
    return json["message"]["plain"]["_0"]
}

@_spi(Package) public func unwrapEnvelope(_ data: Data) throws -> Data {
    return try JSON(data: data)["message"]["plain"]["_0"].rawData()
}

@_spi(Package) public func unwrapEncryptedEnvelope(_ json: JSON) -> Data? {
    return Data(base64Encoded: json["message"]["streamEncrypted"]["_0"].string ?? "")
}

@_spi(Package) public func unwrapEncryptedEnvelope(_ data: Data) throws -> Data? {
    try unwrapEncryptedEnvelope(JSON(data: data))
}