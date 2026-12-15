// Copyright (c) 2026 IntelRyzen
// SPDX-License-Identifier: MPL-2.0

import Foundation
@_spi(Package) import RSDShared

public protocol ServiceProvider {
    /// Opens a ByteStream to a service in RSD
    ///
    /// - Parameters:
    ///   - service: The service name to connect to
    func openStream(for service: String) async throws -> any ByteStream
}

public extension ServiceProvider {
    /// Connects to a RemoteService
    ///
    /// Use this with an existing ServiceProvider to construct a RemoteService
    ///
    /// - Parameters:
    ///   - to: The type of the RemoteService
    func connect<S: RemoteService>(to: S.Type) async throws -> S {
        try await S(stream: openStream(for: S.serviceName))
    }
}