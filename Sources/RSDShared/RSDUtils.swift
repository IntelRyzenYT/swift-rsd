import Foundation
import SwiftyJSON

package func wrapInEnvelope(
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

package func wrapInEnvelope(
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

package func wrapInEncryptedEnvelope(
    _ ciphertext: Data, 
    sequenceNumber: Int, 
    originatedBy origin: String = "host"
) throws -> Data {
    try JSONSerialization.data(withJSONObject: [
        "message": [
            "streamEncrypted": [
                "_0": ciphertext
            ]
        ],
        "originatedBy": origin,
        "sequenceNumber": sequenceNumber
    ])
}

package func unwrapEnvelope(_ json: JSON) -> JSON {
    return json["message"]["plain"]["_0"]
}

package func unwrapEnvelope(_ data: Data) throws -> Data {
    return try JSON(data: data)["message"]["plain"]["_0"].rawData()
}

package func unwrapEncryptedEnvelope(_ json: JSON) -> Data? {
    return Data(base64Encoded: json["message"]["streamEncrypted"]["_0"].string ?? "")
}

package func unwrapEncryptedEnvelope(_ data: Data) throws -> Data? {
    try unwrapEncryptedEnvelope(JSON(data: data))
}