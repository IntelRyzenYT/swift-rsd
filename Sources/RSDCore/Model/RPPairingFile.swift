// Copyright (c) 2026 IntelRyzen
// SPDX-License-Identifier: MPL-2.0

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

    /// Creates a pairing record from its key material and identifier
    ///
    /// - Parameters:
    ///   - privateKey: The host's private pairing key
    ///   - publicKey: The host's public pairing key
    ///   - identifier: The host identifier recorded during pairing
    ///   - altIRK: The optional alternate IRK associated with the pairing
    public init(privateKey: Data, publicKey: Data, identifier: String, altIRK: Data? = nil) {
        self.privateKey = privateKey
        self.publicKey = publicKey
        self.identifier = identifier
        self.altIRK = altIRK
    }

    /// Loads a pairing record from a property-list file
    ///
    /// - Parameter pairingFileURL: The file URL to read
    /// - Throws: If the file cannot be read or decoded
    public init(at pairingFileURL: URL) throws {
        let pairingFileData = try Data(contentsOf: pairingFileURL)
        self = try PropertyListDecoder().decode(RPPairingFile.self, from: pairingFileData)
    }

    /// Encodes the pairing record as an XML property list
    ///
    /// - Returns: The encoded property-list data
    /// - Throws: If the record cannot be encoded
    public func propertyListData() throws -> Data {
        let encoder = PropertyListEncoder()
        encoder.outputFormat = .xml
        return try encoder.encode(self)
    }

    /// Writes the pairing record atomically to a property-list file
    ///
    /// - Parameter pairingFileURL: The file URL to write
    /// - Throws: If encoding or writing the file fails
    public func write(to pairingFileURL: URL) throws {
        try propertyListData().write(to: pairingFileURL, options: .atomic)
    }
}
