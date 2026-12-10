import Foundation

public struct RSDServiceInfo: Sendable {
    public let serviceName: String
    public let port: UInt16
    public let usesRemoteXPC: Bool
}