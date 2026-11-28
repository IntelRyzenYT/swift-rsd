import Foundation

enum CreateListenerRequest: Codable, Sendable {
    case request(Request)
    
    struct Request: Codable, Sendable {
        var createListener: Info
        
        struct Info: Codable, Sendable {
            var key: Data
            var transportProtocolType = "tcp"
        }
    }
    
    static func create(key: Data) -> CreateListenerRequest {
        return .request(.init(createListener: .init(key: key)))
    }
    
    static func createJSON(key: Data) throws -> Data {
        var encoder = JSONEncoder()
        encoder.dataEncodingStrategy = .base64
        
        return try encoder.encode(create(key: key))
    }
}

struct CreateListenerResponse: Codable, Sendable {
    var createListener: Info
    
    struct Info: Codable, Sendable {
        var port: UInt16
    }
}
