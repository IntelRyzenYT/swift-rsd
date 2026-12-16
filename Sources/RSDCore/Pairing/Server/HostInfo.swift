// Copyright (c) 2026 IntelRyzen
// SPDX-License-Identifier: MPL-2.0

import Foundation
import CryptoKit
@_spi(Package) import RSDShared

public struct HostInfo: Sendable {
    /// The display name of the host
    public let name: String
    
    /// UUID Identifier, also used as the pairing file identifier
    public let identifier: String
    
    /// 16-byte IRK sent to the device during Pair-Setup
    public let altIRK: Data
    
    /// 6-byte authTag derived from the altIRK and identifier
    public let authTag: Data
    
    /// Mac model identifier (e.g. Mac17,7)
    public let model: String
    
    /// Wire protocol version during the handshake
    public let wireProtocolVersion: UInt8
    
    /// Whether you want to allow pinless pairing or not
    public let allowsPinlessPairing: Bool
    
    /// Creates host information used during remote pairing
    ///
    /// - Parameters:
    ///   - name: The display name advertised to the device
    ///   - model: The host model identifier advertised during pairing
    ///   - wireProtocolVersion: The Remote Pairing wire protocol version
    ///   - allowsPinlessPairing: Whether to permit pairing without a PIN
    public init(
        name: String = "SwiftRSD",
        model: String = "Mac17,7",
        wireProtocolVersion: UInt8 = 26,
        allowsPinlessPairing: Bool = true
    ) {
        let identifier = Self.uuidV3(dnsName: name)
        let altIRK = SymmetricKey(size: .bits128).withUnsafeBytes { Data($0) }
        
        self.name = name
        self.identifier = identifier
        self.altIRK = altIRK
        self.authTag = SipHash.authTag(altIRK: altIRK, identifier: identifier)
        self.model = model
        self.wireProtocolVersion = wireProtocolVersion
        self.allowsPinlessPairing = allowsPinlessPairing
    }
    
    static func uuidV3(dnsName: String) -> String {
        let namespace: [UInt8] = [
            0x6b, 0xa7, 0xb8, 0x10, 0x9d, 0xad, 0x11, 0xd1,
            0x80, 0xb4, 0x00, 0xc0, 0x4f, 0xd4, 0x30, 0xc8
        ]
        var hash = Array(Insecure.MD5.hash(data: namespace + Array(dnsName.utf8)))
        hash[6] = hash[6] & 0x0f | 0x30
        hash[8] = hash[8] & 0x3f | 0x80
        let uuid = UUID(uuid: (
            hash[0], hash[1], hash[2], hash[3], hash[4], hash[5], hash[6], hash[7],
            hash[8], hash[9], hash[10], hash[11], hash[12], hash[13], hash[14], hash[15]
        ))
        return uuid.uuidString.lowercased()
    }
}
