// Copyright (c) 2026 IntelRyzen
// SPDX-License-Identifier: MPL-2.0

import Foundation
import RSDCore
@_spi(Package) import RSDShared

public enum InstallationProxyError: Error, Sendable {
    case invalidResponse
    case operationFailed(String)
    case operationInProgress
}

public actor InstallationProxyService: RemoteService {
    /// The RSD service name for Installation Proxy
    public static let serviceName = "com.apple.mobile.installation_proxy.shim.remote"

    private let stream: any ByteStream
    private var operationInProgress = false

    /// Creates an Installation Proxy service and performs its RSD check-in
    ///
    /// - Parameter stream: An open stream to Installation Proxy
    /// - Throws: If the RSD check-in fails
    public init(stream: any ByteStream) async throws {
        self.stream = stream
        try await checkIn()
    }

    /// Closes the underlying service stream
    public nonisolated func close() {
        stream.close()
    }

    /// Looks up installed applications
    ///
    /// - Parameters:
    ///   - applicationType: The app type filter, such as `Any`, `User`, or `System`
    ///   - bundleIdentifiers: Optional bundle identifiers to restrict the lookup
    /// - Returns: A dictionary keyed by bundle identifier with each app's metadata
    /// - Throws: If the request fails or the response is invalid
    public func getApps(
        applicationType: String = "Any",
        bundleIdentifiers: [String]? = nil
    ) async throws -> [String: Any] {
        try beginOperation()
        defer { endOperation() }

        var clientOptions: [String: Any] = ["ApplicationType": applicationType]
        if let bundleIdentifiers {
            clientOptions["BundleIDs"] = bundleIdentifiers
        }

        let response = try await request([
            "Command": "Lookup",
            "ClientOptions": clientOptions,
        ])
        try checkForOperationError(in: response)
        guard let results = response["LookupResult"] as? [String: Any] else {
            throw InstallationProxyError.invalidResponse
        }
        return results
    }

    /// Installs an application package
    ///
    /// - Parameters:
    ///   - packagePath: The package path on the device
    ///   - options: Installation options sent as `ClientOptions`
    ///   - progress: Called with progress percentages reported by the service
    /// - Throws: If Installation Proxy reports an error or the operation fails
    public func install(
        packagePath: String,
        options: [String: Any] = [:],
        progress: (@Sendable (UInt64) async -> Void)? = nil
    ) async throws {
        try beginOperation()
        defer { endOperation() }

        try await send([
            "Command": "Install",
            "ClientOptions": options,
            "PackagePath": packagePath,
        ])
        try await waitForCompletion(progress: progress)
    }

    /// Upgrades an installed application from a package
    ///
    /// - Parameters:
    ///   - packagePath: The package path on the device
    ///   - options: Upgrade options sent as `ClientOptions`
    ///   - progress: Called with progress percentages reported by the service
    /// - Throws: If Installation Proxy reports an error or the operation fails
    public func upgrade(
        packagePath: String,
        options: [String: Any] = [:],
        progress: (@Sendable (UInt64) async -> Void)? = nil
    ) async throws {
        try beginOperation()
        defer { endOperation() }

        try await send([
            "Command": "Upgrade",
            "ClientOptions": options,
            "PackagePath": packagePath,
        ])
        try await waitForCompletion(progress: progress)
    }

    /// Uninstalls an application
    ///
    /// - Parameters:
    ///   - bundleIdentifier: The app's bundle identifier
    ///   - options: Uninstall options sent as `ClientOptions`
    ///   - progress: Called with progress percentages reported by the service
    /// - Throws: If Installation Proxy reports an error or the operation fails
    public func uninstall(
        bundleIdentifier: String,
        options: [String: Any] = [:],
        progress: (@Sendable (UInt64) async -> Void)? = nil
    ) async throws {
        try beginOperation()
        defer { endOperation() }

        try await send([
            "Command": "Uninstall",
            "ApplicationIdentifier": bundleIdentifier,
            "ClientOptions": options,
        ])
        try await waitForCompletion(progress: progress)
    }

    /// Checks whether the device supports the requested capabilities
    ///
    /// - Parameters:
    ///   - capabilities: The capability values to check
    ///   - options: Options sent as `ClientOptions`
    /// - Returns: `true` if the device reports that the capabilities match
    /// - Throws: If the request fails or the response is invalid
    public func checkCapabilitiesMatch(
        capabilities: [Any],
        options: [String: Any] = [:]
    ) async throws -> Bool {
        try beginOperation()
        defer { endOperation() }

        let response = try await request([
            "Command": "CheckCapabilitiesMatch",
            "ClientOptions": options,
            "Capabilities": capabilities,
        ])
        try checkForOperationError(in: response)
        guard let result = response["LookupResult"] as? Bool else {
            throw InstallationProxyError.invalidResponse
        }
        return result
    }

    /// Browses installed applications, collecting paged results
    ///
    /// - Parameter options: Browse options sent as `ClientOptions`
    /// - Returns: The application metadata entries returned by the service
    /// - Throws: If Installation Proxy reports an error or the request fails
    public func browse(options: [String: Any] = [:]) async throws -> [[String: Any]] {
        try beginOperation()
        defer { endOperation() }

        try await send([
            "Command": "Browse",
            "ClientOptions": options,
        ])

        var applications: [[String: Any]] = []
        while true {
            let response = try await receive()
            try checkForOperationError(in: response)
            guard let currentList = response["CurrentList"] as? [[String: Any]] else {
                return applications
            }
            applications.append(contentsOf: currentList)
            if response["Status"] as? String == "Complete" {
                return applications
            }
        }
    }

    private func waitForCompletion(
        progress: (@Sendable (UInt64) async -> Void)?
    ) async throws {
        while true {
            let response = try await receive()
            try checkForOperationError(in: response)

            if let percent = response["PercentComplete"] as? UInt64 {
                await progress?(percent)
            }
            if response["Status"] as? String == "Complete" {
                return
            }
        }
    }

    private func request(_ message: [String: Any]) async throws -> [String: Any] {
        try await send(message)
        return try await receive()
    }

    private func checkIn() async throws {
        let response = try await request([
            "Label": "",
            "ProtocolVersion": "2",
            "Request": "RSDCheckin",
        ])
        try checkForOperationError(in: response)
        guard response["Request"] as? String == "RSDCheckin" else {
            throw InstallationProxyError.invalidResponse
        }

        let startService = try await receive()
        try checkForOperationError(in: startService)
        guard startService["Request"] as? String == "StartService" else {
            throw InstallationProxyError.invalidResponse
        }
    }

    private func checkForOperationError(in response: [String: Any]) throws {
        if let error = response["ErrorDescription"] as? String
            ?? response["Error"] as? String {
            throw InstallationProxyError.operationFailed(error)
        }
    }

    private func beginOperation() throws {
        guard !operationInProgress else {
            throw InstallationProxyError.operationInProgress
        }
        operationInProgress = true
    }

    private func endOperation() {
        operationInProgress = false
    }

    private func send(_ message: [String: Any]) async throws {
        let body = try PropertyListSerialization.data(fromPropertyList: message, format: .xml, options: 0)
        guard !body.isEmpty, body.count <= 16 * 1024 * 1024,
              let length = UInt32(exactly: body.count) else {
            throw InstallationProxyError.invalidResponse
        }
        var packet = withUnsafeBytes(of: length.bigEndian) { Data($0) }
        packet.append(body)
        try await stream.write(packet)
    }

    private func receive() async throws -> [String: Any] {
        let header = try await stream.readExactly(exactLength: 4)
        let length = header.reduce(0) { ($0 << 8) | Int($1) }
        guard length > 0, length <= 16 * 1024 * 1024 else {
            throw InstallationProxyError.invalidResponse
        }
        var body = Data()
        body.reserveCapacity(length)
        while body.count < length {
            guard let chunk = try await stream.read(maxLength: min(length - body.count, 64 * 1024)),
                  !chunk.isEmpty else {
                throw RSDError.unexpectedEOF
            }
            body.append(chunk)
        }
        guard let response = try PropertyListSerialization.propertyList(from: body, format: nil) as? [String: Any] else {
            throw InstallationProxyError.invalidResponse
        }
        return response
    }
}
