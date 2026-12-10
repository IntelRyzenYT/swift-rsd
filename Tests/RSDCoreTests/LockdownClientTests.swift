import Testing
import Foundation
import RSDShared
@testable import RSDCore

final class MockLockdownStream: ByteStream, @unchecked Sendable {
    private let lock = NSLock()
    private var pending: Data
    private var closed = false
    private(set) var written = Data()

    init(response: [String: Any]?) {
        if let response,
           let body = try? PropertyListSerialization.data(fromPropertyList: response, format: .xml, options: 0) {
            pending = withUnsafeBytes(of: UInt32(body.count).bigEndian) { Data($0) } + body
        } else {
            pending = Data()
        }
    }

    var isClosed: Bool {
        lock.withLock { closed }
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
        lock.withLock { written.append(data) }
    }

    func close() {
        lock.withLock { closed = true }
    }
}

@Suite("Tests for LockdownClient")
struct LockdownClientTests {
    @Test
    func getValueSendsFramedGetValueRequest() async throws {
        let stream = MockLockdownStream(response: ["Key": "UniqueDeviceID", "Value": "00008101-000C508834F3A01E"])
        let client = LockdownClient(stream: stream)
        _ = try await client.getValue(key: "UniqueDeviceID")

        let written = stream.written
        #expect(written.count > 4)
        let length = written.prefix(4).reduce(0) { $0 << 8 | Int($1) }
        #expect(length == written.count - 4)
        let request = try #require(
            try PropertyListSerialization.propertyList(from: written.dropFirst(4), format: nil) as? [String: String]
        )
        #expect(request["Request"] == "GetValue")
        #expect(request["Key"] == "UniqueDeviceID")
        #expect(request["Label"] != nil)
    }

    @Test
    func getValueReturnsUDID() async throws {
        let stream = MockLockdownStream(response: ["Key": "UniqueDeviceID", "Value": "00008101-000C508834F3A01E"])
        let udid = try await LockdownClient(stream: stream).getValue(key: "UniqueDeviceID")
        #expect(udid == "00008101-000C508834F3A01E")
    }

    @Test
    func getValueThrowsLockdowndError() async throws {
        let stream = MockLockdownStream(response: ["Error": "InvalidHostID", "Request": "GetValue"])
        await #expect {
            try await LockdownClient(stream: stream).getValue(key: "UniqueDeviceID")
        } throws: { error in
            if case LockdownError.lockdownd("InvalidHostID") = error { return true }
            return false
        }
    }

    @Test
    func getValueThrowsWhenValueMissing() async throws {
        let stream = MockLockdownStream(response: ["Key": "UniqueDeviceID"])
        await #expect {
            try await LockdownClient(stream: stream).getValue(key: "UniqueDeviceID")
        } throws: { error in
            if case LockdownError.missingValue("UniqueDeviceID") = error { return true }
            return false
        }
    }

    @Test
    func getValueTimesOutAndClosesStream() async throws {
        let stream = MockLockdownStream(response: nil)
        let client = LockdownClient(stream: stream, timeout: .milliseconds(200))
        await #expect {
            try await client.getValue(key: "UniqueDeviceID")
        } throws: { error in
            if case LockdownError.timedOut = error { return true }
            return false
        }
        #expect(stream.isClosed)
    }
}
