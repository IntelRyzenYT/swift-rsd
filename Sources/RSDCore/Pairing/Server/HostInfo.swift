import Foundation

public struct HostInfo {
    /// The display name of the host
    public var name: String
    
    /// UUID Identifier
    public var identifier: String
    
    /// 32-bit generated authTag
    public var authTag: Data
    
    /// Mac model identifier (e.g. Mac17,7)
    public var model: String
    
    /// Wire protocol version during the handshake
    public var wireProtocolVersion: UInt8
    
    /// Whether you want to allow pinless pairing or not
    public var allowsPinlessPairing: Bool
}
