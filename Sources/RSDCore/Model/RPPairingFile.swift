import Foundation

public struct RPPairingFile: Codable, Sendable {
    var privateKey: Data
    var publicKey: Data
    var identifier: String

    enum CodingKeys: String, CodingKey {
        case privateKey = "private_key"
        case publicKey = "public_key"
        case identifier  //remain unchanged
    }

    public init(at pairingFileURL: URL) throws {
        let pairingFileData = try Data(contentsOf: pairingFileURL)
        self = try PropertyListDecoder().decode(RPPairingFile.self, from: pairingFileData)
    }
}