import Foundation
import RSDShared

public enum LockdownError: Error, Sendable {
    case timedOut
    case invalidResponse
    case lockdownd(_ error: String)
    case missingValue(_ key: String)
}

public actor LockdownClient {
    public static let defaultHost = "10.7.0.1"
    public static let defaultPort: UInt16 = 62078

    private let stream: any ByteStream
    private let timeout: Duration

    init(stream: any ByteStream, timeout: Duration = .seconds(5)) {
        self.stream = stream
        self.timeout = timeout
    }

    public init(
        host: String = LockdownClient.defaultHost,
        port: UInt16 = LockdownClient.defaultPort,
        timeout: Duration = .seconds(5)
    ) throws {
        let queue = DispatchQueue(label: "com.intelryzen.swiftrsd.lockdown")
        self.init(
            stream: try NetworkByteStream(host: host, port: port, queue: queue),
            timeout: timeout
        )
    }

    public static func fetchUDID(
        host: String = LockdownClient.defaultHost,
        port: UInt16 = LockdownClient.defaultPort,
        timeout: Duration = .seconds(5)
    ) async throws -> String {
        let client = try LockdownClient(host: host, port: port, timeout: timeout)
        defer { client.close() }
        return try await client.getValue(key: "UniqueDeviceID")
    }

    public func getValue(key: String) async throws -> String {
        let start = ContinuousClock.now
        let timer = Task {
            try await Task.sleep(for: timeout)
            stream.close()
        }
        defer { timer.cancel() }

        let response: [String: Any]
        do {
            try await send(["Label": "swift-rsd", "Request": "GetValue", "Key": key])
            response = try await receive()
        } catch {
            if ContinuousClock.now - start >= timeout {
                throw LockdownError.timedOut
            }
            throw error
        }

        if let error = response["Error"] as? String {
            throw LockdownError.lockdownd(error)
        }
        guard let value = response["Value"] as? String, !value.isEmpty else {
            throw LockdownError.missingValue(key)
        }
        return value
    }

    public nonisolated func close() {
        stream.close()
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
