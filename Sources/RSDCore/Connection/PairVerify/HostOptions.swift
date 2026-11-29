import CryptoKit
import Foundation
import RSDShared

enum HostOptionsRequest: Codable, Sendable {
    case request(Handshake)
    
    enum Handshake: Codable, Sendable {
        case handshake(Contents)
        
        struct Contents: Codable, Sendable {
            var hostOptions: HostOptions
            var wireProtocolVersion: Int

            init() {
                self.hostOptions = HostOptions()
                self.wireProtocolVersion = RSDConstants.wireProtocolVersion
            }
            
            struct HostOptions: Codable, Sendable {
                var attemptPairVerify = true
            }
        }
    }
    
    static func create() -> HostOptionsRequest {
        return .request(.handshake(.init()))
    }
    
    static func createJSON() throws -> Data {
        let request = create()
        return try JSONEncoder().encode(request)
    }
}