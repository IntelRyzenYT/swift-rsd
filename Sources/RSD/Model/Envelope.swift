import Foundation

struct Envelope<Request: Codable & Sendable>: Codable, Sendable {
    var message: Message
    var originatedBy: String = "host"
    var sequenceNumber: UInt64

    enum Message: Codable, Sendable {
        case plain(Request)
        case streamEncrypted(Data)
    }
}

extension Envelope {
    static func createPlain(request: Request, sequenceNumber: UInt64) -> Envelope {
        Envelope(message: .plain(request), sequenceNumber: sequenceNumber)
    }

    static func createPlainJSON(request: Request, sequenceNumber: UInt64) throws -> Data {
        let encoder = JSONEncoder()
        encoder.dataEncodingStrategy = .base64
        return try encoder.encode(createPlain(request: request, sequenceNumber: sequenceNumber))
    }
}

extension Envelope where Request == JSONValue {
    static func createPlainJSON(content: Data, sequenceNumber: UInt64) throws -> Data {
        let request = try JSONDecoder().decode(JSONValue.self, from: content)
        guard case .object = request else {
            throw DeviceConnectionError.invalidState("plain RPPairing request must be a JSON object")
        }
        return try createPlainJSON(request: request, sequenceNumber: sequenceNumber)
    }
}

extension Envelope where Request == Data {
    static func createEncrypted(ciphertext: Data, sequenceNumber: UInt64) -> Envelope {
        Envelope(message: .streamEncrypted(ciphertext), sequenceNumber: sequenceNumber)
    }

    static func createEncryptedJSON(ciphertext: Data, sequenceNumber: UInt64) throws -> Data {
        let encoder = JSONEncoder()
        encoder.dataEncodingStrategy = .base64
        return try encoder.encode(createEncrypted(ciphertext: ciphertext, sequenceNumber: sequenceNumber))
    }
}

extension Envelope {
    static func decodePlainContent(fromJSON jsonData: Data) throws -> Data {
        let json = try JSONSerialization.jsonObject(with: jsonData)
        guard
            let envelope = json as? [String: Any],
            let message = envelope["message"] as? [String: Any],
            let plain = message["plain"] as? [String: Any],
            let payload = plain["_0"]
        else {
            throw DeviceConnectionError.invalidState("invalid plain RPPairing envelope")
        }

        return try JSONSerialization.data(
            withJSONObject: payload,
            options: [.fragmentsAllowed]
        )
    }

    static func decodeEncryptedContent(fromJSON jsonData: Data) throws -> Data {
        let json = try JSONSerialization.jsonObject(with: jsonData)
        guard
            let envelope = json as? [String: Any],
            let message = envelope["message"] as? [String: Any],
            let encrypted = message["streamEncrypted"] as? [String: Any],
            let encodedCiphertext = encrypted["_0"] as? String,
            let ciphertext = Data(base64Encoded: encodedCiphertext)
        else {
            throw DeviceConnectionError.invalidState("invalid encrypted RPPairing envelope")
        }

        return ciphertext
    }
}

indirect enum JSONValue: Codable, Sendable {
    case object([ObjectEntry])
    case array([JSONValue])
    case string(String)
    case integer(Int64)
    case unsigned(UInt64)
    case number(Double)
    case bool(Bool)
    case null

    struct ObjectEntry: Sendable {
        let key: String
        let value: JSONValue
    }

    private struct Key: CodingKey, Hashable {
        let stringValue: String
        let intValue: Int?

        init(_ stringValue: String) {
            self.stringValue = stringValue
            self.intValue = nil
        }

        init?(stringValue: String) {
            self.stringValue = stringValue
            self.intValue = nil
        }

        init?(intValue: Int) {
            self.stringValue = String(intValue)
            self.intValue = intValue
        }
    }

    init(from decoder: Decoder) throws {
        if let container = try? decoder.singleValueContainer() {
            if container.decodeNil() {
                self = .null
                return
            }
            if let value = try? container.decode(Bool.self) {
                self = .bool(value)
                return
            }
            if let value = try? container.decode(Int64.self) {
                self = .integer(value)
                return
            }
            if let value = try? container.decode(UInt64.self) {
                self = .unsigned(value)
                return
            }
            if let value = try? container.decode(Double.self) {
                self = .number(value)
                return
            }
            if let value = try? container.decode(String.self) {
                self = .string(value)
                return
            }
        }

        if let container = try? decoder.container(keyedBy: Key.self) {
            var object: [ObjectEntry] = []
            for key in container.allKeys {
                object.append(
                    ObjectEntry(
                        key: key.stringValue,
                        value: try container.decode(JSONValue.self, forKey: key)
                    )
                )
            }
            self = .object(object)
            return
        }

        if var container = try? decoder.unkeyedContainer() {
            var array: [JSONValue] = []
            while !container.isAtEnd {
                array.append(try container.decode(JSONValue.self))
            }
            self = .array(array)
            return
        }

        throw DecodingError.dataCorrupted(
            .init(codingPath: decoder.codingPath, debugDescription: "Invalid JSON value")
        )
    }

    func encode(to encoder: Encoder) throws {
        switch self {
        case .object(let object):
            var container = encoder.container(keyedBy: Key.self)
            for entry in object {
                try container.encode(entry.value, forKey: Key(entry.key))
            }
        case .array(let array):
            var container = encoder.unkeyedContainer()
            for value in array {
                try container.encode(value)
            }
        case .string(let value):
            var container = encoder.singleValueContainer()
            try container.encode(value)
        case .integer(let value):
            var container = encoder.singleValueContainer()
            try container.encode(value)
        case .unsigned(let value):
            var container = encoder.singleValueContainer()
            try container.encode(value)
        case .number(let value):
            var container = encoder.singleValueContainer()
            try container.encode(value)
        case .bool(let value):
            var container = encoder.singleValueContainer()
            try container.encode(value)
        case .null:
            var container = encoder.singleValueContainer()
            try container.encodeNil()
        }
    }
}
