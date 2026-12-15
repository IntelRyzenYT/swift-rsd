// Copyright (c) 2026 IntelRyzen
// SPDX-License-Identifier: MPL-2.0

import Testing
import Foundation
@_spi(Package) import RSDShared
@testable import RSDCore

final class MockLockdownStream: ByteStream, @unchecked Sendable {
    private let lock = NSLock()
    private var pending = Data()
    private var closed = false
    private var sent = Data()

    init(responses: [[String: Any]]) {
        for response in responses {
            let body = try! PropertyListSerialization.data(fromPropertyList: response, format: .xml, options: 0)
            pending += withUnsafeBytes(of: UInt32(body.count).bigEndian) { Data($0) } + body
        }
    }

    var isClosed: Bool {
        lock.withLock { closed }
    }

    var requests: [[String: String]] {
        var data = lock.withLock { sent }
        var result: [[String: String]] = []
        while data.count >= 4 {
            let length = data.prefix(4).reduce(0) { $0 << 8 | Int($1) }
            let body = data.dropFirst(4).prefix(length)
            if let plist = try? PropertyListSerialization.propertyList(from: Data(body), format: nil) as? [String: String] {
                result.append(plist)
            }
            data = Data(data.dropFirst(4 + length))
        }
        return result
    }

    func read(maxLength: Int) async throws -> Data? {
        while true {
            let chunk: Data? = lock.withLock {
                if !pending.isEmpty {
                    let chunk = pending.prefix(maxLength)
                    pending.removeFirst(chunk.count)
                    return Data(chunk)
                }
                return closed ? Data() : nil
            }
            if let chunk {
                return chunk.isEmpty ? nil : chunk
            }
            try await Task.sleep(for: .milliseconds(5))
        }
    }

    func write(_ data: Data) async throws {
        lock.withLock { sent.append(data) }
    }

    func close() {
        lock.withLock { closed = true }
    }
}

@Suite("Tests for LockdownClient")
struct LockdownClientTests {
    static let udid = "00008101-000C508834F3A01E"
    static var checkInReplies: [[String: Any]] {
        [["Request": "RSDCheckin"], ["Request": "StartService"]]
    }

    @Test
    func serviceNameIsTrustedRemoteLockdown() {
        #expect(LockdownClient.serviceName == "com.apple.mobile.lockdown.remote.trusted")
    }

    @Test
    func remoteServiceInitChecksInBeforeRequests() async throws {
        let stream = MockLockdownStream(responses: Self.checkInReplies + [["Key": "UniqueDeviceID", "Value": Self.udid]])
        let client = try await LockdownClient(stream: stream)
        let udid = try await client.getValue(key: "UniqueDeviceID")

        #expect(udid == Self.udid)
        let requests = stream.requests
        #expect(requests.count == 2)
        #expect(requests.first?["Request"] == "RSDCheckin")
        #expect(requests.first?["ProtocolVersion"] == "2")
        #expect(requests.last?["Request"] == "GetValue")
        #expect(requests.last?["Key"] == "UniqueDeviceID")
    }

    @Test
    func checkInFailsWithoutStartService() async throws {
        let stream = MockLockdownStream(responses: [["Request": "RSDCheckin"], ["Request": "Unexpected"]])
        await #expect {
            _ = try await LockdownClient(stream: stream)
        } throws: { error in
            if case LockdownError.invalidResponse = error { return true }
            return false
        }
    }

    @Test
    func getValueReturnsUDID() async throws {
        let stream = MockLockdownStream(responses: [["Key": "UniqueDeviceID", "Value": Self.udid]])
        let udid = try await LockdownClient(connection: stream).getValue(key: "UniqueDeviceID")
        #expect(udid == Self.udid)
    }

    @Test
    func getValueThrowsLockdowndError() async throws {
        let stream = MockLockdownStream(responses: [["Error": "InvalidHostID", "Request": "GetValue"]])
        await #expect {
            try await LockdownClient(connection: stream).getValue(key: "UniqueDeviceID")
        } throws: { error in
            if case LockdownError.lockdownd("InvalidHostID") = error { return true }
            return false
        }
    }

    @Test
    func getValueThrowsWhenValueMissing() async throws {
        let stream = MockLockdownStream(responses: [["Key": "UniqueDeviceID"]])
        await #expect {
            try await LockdownClient(connection: stream).getValue(key: "UniqueDeviceID")
        } throws: { error in
            if case LockdownError.missingValue("UniqueDeviceID") = error { return true }
            return false
        }
    }

    @Test
    func getValueTimesOutAndClosesStream() async throws {
        let stream = MockLockdownStream(responses: [])
        let client = LockdownClient(connection: stream, timeout: .milliseconds(200))
        await #expect {
            try await client.getValue(key: "UniqueDeviceID")
        } throws: { error in
            if case LockdownError.timedOut = error { return true }
            return false
        }
        #expect(stream.isClosed)
    }
}
