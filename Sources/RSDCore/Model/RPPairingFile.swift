import Foundation

public struct RPPairingFile: Codable, Sendable {
    var privateKey: Data
    var publicKey: Data
    var identifier: String
    var altIRK: Data?

    enum CodingKeys: String, CodingKey {
        case privateKey = "private_key"
        case publicKey = "public_key"
        case identifier  //remain unchanged
        case altIRK = "alt_irk"
    }

    public init(privateKey: Data, publicKey: Data, identifier: String, altIRK: Data? = nil) {
        self.privateKey = privateKey
        self.publicKey = publicKey
        self.identifier = identifier
        self.altIRK = altIRK
    }

    public init(at pairingFileURL: URL) throws {
        let pairingFileData = try Data(contentsOf: pairingFileURL)
        self = try PropertyListDecoder().decode(RPPairingFile.self, from: pairingFileData)
    }

    public func propertyListData() throws -> Data {
        let encoder = PropertyListEncoder()
        encoder.outputFormat = .xml
        return try encoder.encode(self)
    }

    public func write(to pairingFileURL: URL) throws {
        try propertyListData().write(to: pairingFileURL, options: .atomic)
    }
}
