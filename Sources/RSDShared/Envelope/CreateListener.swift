import Foundation

package enum CreateListenerRequest: Codable, Sendable {
    case request(Request)
    
    package struct Request: Codable, Sendable {
        package var createListener: Info
        
        package struct Info: Codable, Sendable {
            package var key: Data
            package var transportProtocolType = "tcp"
        }
    }
    
    package static func create(key: Data) -> CreateListenerRequest {
        return .request(.init(createListener: .init(key: key)))
    }
    
    package static func createJSON(key: Data) throws -> Data {
        let encoder = JSONEncoder()
        encoder.dataEncodingStrategy = .base64
        
        return try encoder.encode(create(key: key))
    }
}

package struct CreateListenerResponse: Codable, Sendable {
    package var createListener: Info
    
    package struct Info: Codable, Sendable {
        package var port: UInt16
    }
}
