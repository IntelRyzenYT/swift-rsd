// Copyright (c) 2026 IntelRyzen
// SPDX-License-Identifier: MPL-2.0

import Foundation
@_spi(Package) import RSDShared

public protocol RemoteService {
    /// The service name to be used by RemoteDevice
    ///
    /// This is the RSD service name, for example: com.apple.mobile.lockdown.remote.trusted
    /// RemoteDevice uses it for connections
    static var serviceName: String { get }

    /// Creates a new RemoteService
    ///
    /// - Parameters:
    ///   - stream: an existing ByteStream to serve the connection
    init(stream: any ByteStream) async throws
}
