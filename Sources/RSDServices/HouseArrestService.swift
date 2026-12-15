// Copyright (c) 2026 IntelRyzen
// SPDX-License-Identifier: MPL-2.0

import Foundation
import RSDCore
@_spi(Package) import RSDShared

public actor HouseArrestService: RemoteService {
    /// The RSD service name for House Arrest
    public static let serviceName = "com.apple.mobile.house_arrest.shim.remote"
    
    private let stream: any ByteStream

    private enum VendCommand: String {
        case vendDocuments = "VendDocuments"
        case vendContainer = "VendContainer"
    }
    
    private enum VendState {
        case ready
        case inProgress
        case vended
        case unusable
    }

    private var vendState = VendState.ready

    private enum HouseArrestError: LocalizedError {
        case invalidResponse
        case operationFailed(String)
        case vendInProgress
        case alreadyVended
        case connectionUnusable

        var errorDescription: String? {
            switch self {
            case .invalidResponse:
                "House Arrest responded with an invalid response."
            case .operationFailed(let error):
                "The operation failed with an error: \(error)"
            case .vendInProgress:
                "A House Arrest vend operation is already in progress."
            case .alreadyVended:
                "This House Arrest connection has already been vended."
            case .connectionUnusable:
                "The House Arrest connection cannot be reused after an incomplete vend."
            }
        }
    }
    
    /// Creates a House Arrest service and performs its RSD check-in
    ///
    /// - Parameter stream: An open stream to the House Arrest service
    /// - Throws: If the RSD check-in fails
    public init(stream: any ByteStream) async throws {
        self.stream = stream
        try await checkIn()
    }

    /// Vends an app's full container over AFC
    ///
    /// - Parameter bundleIdentifier: The app's bundle identifier
    /// - Returns: An AFC service rooted at the app container
    /// - Throws: If the app cannot be vended or the response is invalid
    public func vendContainer(bundleIdentifier: String) async throws -> AFCService {
        return try await vend(bundleIdentifier: bundleIdentifier, command: .vendContainer)
    }
    
    /// Vends an app's Documents directory over AFC
    ///
    /// - Parameter bundleIdentifier: The app's bundle identifier
    /// - Returns: An AFC service rooted at the app's Documents directory
    /// - Throws: If the app cannot be vended or the response is invalid
    public func vendDocuments(bundleIdentifier: String) async throws -> AFCService {
        return try await vend(bundleIdentifier: bundleIdentifier, command: .vendDocuments)
    }
    
    private func vend(bundleIdentifier: String, command: VendCommand) async throws -> AFCService {
        try handleVendState()

        let request = [
            "Command": command.rawValue,
            "Identifier": bundleIdentifier
        ]

        do {
            let response = try await self.request(request)
            if let error = operationError(in: response) {
                vendState = .ready
                throw HouseArrestError.operationFailed(error)
            }

            let service = try await AFCService(stream: self.stream, shouldCheckin: false)
            vendState = .vended
            return service
        } catch {
            if case .inProgress = vendState {
                vendState = .unusable
            }
            throw error
        }
    }

    private func handleVendState() throws {
        switch vendState {
        case .ready:
            vendState = .inProgress
            return
        case .inProgress:
            throw HouseArrestError.vendInProgress
        case .vended:
            throw HouseArrestError.alreadyVended
        case .unusable:
            throw HouseArrestError.connectionUnusable
        }
    }
    
    private func request(_ message: [String: Any]) async throws -> [String: Any] {
        try await send(message)
        return try await receive()
    }
    
    private func send(_ message: [String: Any]) async throws {
        let body = try PropertyListSerialization.data(fromPropertyList: message, format: .xml, options: 0)
        guard !body.isEmpty, body.count <= 16 * 1024 * 1024,
              let length = UInt32(exactly: body.count) else {
            throw HouseArrestError.invalidResponse
        }
        var packet = withUnsafeBytes(of: length.bigEndian) { Data($0) }
        packet.append(body)
        try await stream.write(packet)
    }

    private func receive() async throws -> [String: Any] {
        let header = try await stream.readExactly(exactLength: 4)
        let length = header.reduce(0) { ($0 << 8) | Int($1) }
        guard length > 0, length <= 16 * 1024 * 1024 else {
            throw HouseArrestError.invalidResponse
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
            throw HouseArrestError.invalidResponse
        }
        return response
    }
    
    private func checkIn() async throws {
        let response = try await request([
            "Label": "",
            "ProtocolVersion": "2",
            "Request": "RSDCheckin",
        ])
        try checkForOperationError(in: response)
        guard response["Request"] as? String == "RSDCheckin" else {
            throw HouseArrestError.invalidResponse
        }

        let startService = try await receive()
        try checkForOperationError(in: startService)
        guard startService["Request"] as? String == "StartService" else {
            throw HouseArrestError.invalidResponse
        }
    }
    
    private func checkForOperationError(in response: [String: Any]) throws {
        if let error = operationError(in: response) {
            throw HouseArrestError.operationFailed(error)
        }
    }

    private func operationError(in response: [String: Any]) -> String? {
        response["ErrorDescription"] as? String ?? response["Error"] as? String
    }
}