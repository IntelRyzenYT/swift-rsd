// Copyright (c) 2026 IntelRyzen
// SPDX-License-Identifier: MPL-2.0

import Foundation
@_spi(Package) import RSDShared

public enum LockdownError: Error, Sendable {
    case timedOut
    case invalidResponse
    case lockdownd(_ error: String)
    case missingValue(_ key: String)
}

public actor LockdownClient: RemoteService {
    /// The RSD service name for the trusted Lockdown service
    public static let serviceName = "com.apple.mobile.lockdown.remote.trusted"

    private let stream: any ByteStream
    private let timeout: Duration

    init(connection stream: any ByteStream, timeout: Duration = .seconds(5)) {
        self.stream = stream
        self.timeout = timeout
    }

    /// Creates a Lockdown client and performs the RSD service check-in
    ///
    /// - Parameter stream: An open stream to the Lockdown service
    /// - Throws: If the check-in fails or the stream cannot be read
    public init(stream: any ByteStream) async throws {
        self.init(connection: stream)
        try await checkIn()
    }

    /// Requests a value from the Lockdown service
    ///
    /// - Parameter key: The key to look up
    /// - Returns: The non-empty string value for the key
    /// - Throws: If Lockdown rejects the request or the value is missing
    public func getValue(key: String) async throws -> String {
        let response = try await request(["Label": "swift-rsd", "Request": "GetValue", "Key": key])

        if let error = response["Error"] as? String {
            throw LockdownError.lockdownd(error)
        }
        guard let value = response["Value"] as? String, !value.isEmpty else {
            throw LockdownError.missingValue(key)
        }
        return value
    }

    /// Closes the underlying service stream
    public nonisolated func close() {
        stream.close()
    }

    private func checkIn() async throws {
        let checkIn = try await request(["Label": "swift-rsd", "ProtocolVersion": "2", "Request": "RSDCheckin"])
        if let error = checkIn["Error"] as? String {
            throw LockdownError.lockdownd(error)
        }
        guard checkIn["Request"] as? String == "RSDCheckin" else {
            throw LockdownError.invalidResponse
        }

        let startService = try await withTimeout { try await self.receive() }
        if let error = startService["Error"] as? String {
            throw LockdownError.lockdownd(error)
        }
        guard startService["Request"] as? String == "StartService" else {
            throw LockdownError.invalidResponse
        }
    }

    private func request(_ message: [String: String]) async throws -> [String: Any] {
        try await withTimeout {
            try await self.send(message)
            return try await self.receive()
        }
    }

    private func withTimeout(_ operation: () async throws -> [String: Any]) async throws -> [String: Any] {
        let start = ContinuousClock.now
        let timer = Task {
            try await Task.sleep(for: timeout)
            stream.close()
        }
        defer { timer.cancel() }

        do {
            return try await operation()
        } catch {
            if ContinuousClock.now - start >= timeout {
                throw LockdownError.timedOut
            }
            throw error
        }
    }

    private func send(_ message: [String: String]) async throws {
        let body = try PropertyListSerialization.data(fromPropertyList: message, format: .xml, options: 0)
        var packet = withUnsafeBytes(of: UInt32(body.count).bigEndian) { Data($0) }
        packet.append(body)
        try await stream.write(packet)
    }

    private func receive() async throws -> [String: Any] {
        let header = try await stream.readExactly(exactLength: 4)
        let length = header.reduce(0) { $0 << 8 | Int($1) }
        guard length > 0, length <= 1 << 20 else {
            throw LockdownError.invalidResponse
        }
        let body = try await stream.readExactly(exactLength: length)
        guard let plist = try PropertyListSerialization.propertyList(from: body, format: nil) as? [String: Any] else {
            throw LockdownError.invalidResponse
        }
        return plist
    }
}
