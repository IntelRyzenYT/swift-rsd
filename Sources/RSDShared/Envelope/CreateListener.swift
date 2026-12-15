// Copyright (c) 2026 IntelRyzen
// SPDX-License-Identifier: MPL-2.0

import Foundation

@_spi(Package) public enum CreateListenerRequest: Codable, Sendable {
    case request(Request)
    
    @_spi(Package) public struct Request: Codable, Sendable {
        @_spi(Package) public var createListener: Info
        
        @_spi(Package) public struct Info: Codable, Sendable {
            @_spi(Package) public var key: Data
            @_spi(Package) public var transportProtocolType = "tcp"
        }
    }
    
    @_spi(Package) public static func create(key: Data) -> CreateListenerRequest {
        return .request(.init(createListener: .init(key: key)))
    }
    
    @_spi(Package) public static func createJSON(key: Data) throws -> Data {
        let encoder = JSONEncoder()
        encoder.dataEncodingStrategy = .base64
        
        return try encoder.encode(create(key: key))
    }
}

@_spi(Package) public struct CreateListenerResponse: Codable, Sendable {
    @_spi(Package) public var createListener: Info
    
    @_spi(Package) public struct Info: Codable, Sendable {
        @_spi(Package) public var port: UInt16
    }
}
