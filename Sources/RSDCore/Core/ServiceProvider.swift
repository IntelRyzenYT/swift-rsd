import Foundation
@_spi(Package) import RSDShared

public protocol ServiceProvider {
    func openStream(for service: String) async throws -> any ByteStream
}

public extension ServiceProvider {
    func connect<S: RemoteService>(to: S.Type) async throws -> S {
        try await S(stream: openStream(for: S.serviceName))
    }
}