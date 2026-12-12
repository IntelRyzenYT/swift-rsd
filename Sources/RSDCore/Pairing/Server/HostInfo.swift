import Foundation

public struct HostInfo: Sendable {
    /// The display name of the host
    public let name: String
    
    /// UUID Identifier
    public let identifier: String
    
    /// 16-bit generated authTag
    public let authTag: Data
    
    /// Mac model identifier (e.g. Mac17,7)
    public let model: String
    
    /// Wire protocol version during the handshake
    public let wireProtocolVersion: UInt8
    
    /// Whether you want to allow pinless pairing or not
    public let allowsPinlessPairing: Bool
    
    
    public static func `default`() -> HostInfo {
        return .init(
            name: "SwiftRSD", 
            identifier: "", 
            authTag: Data(repeating: 0, count: 16), 
            model: "Mac17,7", 
            wireProtocolVersion: 26, 
            allowsPinlessPairing: true
        )
    }
}
