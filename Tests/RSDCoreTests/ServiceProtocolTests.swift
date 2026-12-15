// Copyright (c) 2026 IntelRyzen
// SPDX-License-Identifier: MPL-2.0

import Foundation
import Testing
@_spi(Package) import RSDShared
@testable import RSDServices

private actor AsyncGate {
    private var isEntered = false
    private var enteredContinuation: CheckedContinuation<Void, Never>?
    private var releaseContinuation: CheckedContinuation<Void, Never>?

    func pause() async {
        isEntered = true
        enteredContinuation?.resume()
        await withCheckedContinuation { releaseContinuation = $0 }
    }

    func waitUntilEntered() async {
        guard !isEntered else { return }
        await withCheckedContinuation { enteredContinuation = $0 }
    }

    func release() {
        releaseContinuation?.resume()
        releaseContinuation = nil
    }
}

private final class MockServiceStream: ByteStream, @unchecked Sendable {
    private let lock = NSLock()
    private let readGate = AsyncGate()
    private var incoming: Data
    private var outgoing = Data()
    private var pauseNextRead = false

    init(responses: Data) {
        incoming = responses
    }

    func blockNextRead() {
        lock.withLock { pauseNextRead = true }
    }

    func waitUntilReadIsBlocked() async {
        await readGate.waitUntilEntered()
    }

    func releaseBlockedRead() async {
        await readGate.release()
    }

    var sent: Data {
        lock.withLock { outgoing }
    }

    func read(maxLength: Int) async throws -> Data? {
        let shouldPause = lock.withLock {
            let shouldPause = pauseNextRead
            pauseNextRead = false
            return shouldPause
        }
        if shouldPause {
            await readGate.pause()
        }

        return lock.withLock {
            guard !incoming.isEmpty else { return nil }
            let count = min(maxLength, incoming.count, 3)
            let chunk = Data(incoming.prefix(count))
            incoming.removeFirst(count)
            return chunk
        }
    }

    func write(_ data: Data) async throws {
        lock.withLock { outgoing.append(data) }
    }

    func close() {}
}

@Suite("Service protocol behavior")
struct ServiceProtocolTests {
    @Test
    func installationProxyRejectsConcurrentOperations() async throws {
        var responses = try checkInResponses()
        responses.append(try plistResponse(["Status": "Complete"]))
        let stream = MockServiceStream(responses: responses)
        let service = try await InstallationProxyService(stream: stream)
        stream.blockNextRead()

        let firstOperation = Task {
            try await service.install(packagePath: "/app.ipa")
        }
        await stream.waitUntilReadIsBlocked()

        #expect(await installIsRejectedWhileOperationIsInProgress(service))

        await stream.releaseBlockedRead()
        try await firstOperation.value
    }

    @Test
    func fileLockUsesReferenceOpcodeAndPayload() async throws {
        let stream = MockServiceStream(responses: afcStatusResponse(.success))
        let service = try await AFCService(stream: stream, shouldCheckin: false)
        let handle = AFCFileHandle(service: service, descriptor: 42, path: "/test")

        try await handle.lock(.exclusive)

        #expect(readUInt64LE(stream.sent, at: 32) == 0x1B)
        #expect(readUInt64LE(stream.sent, at: 40) == 42)
        #expect(readUInt64LE(stream.sent, at: 48) == 6)
    }

    private func checkInResponses() throws -> Data {
        try plistResponse(["Request": "RSDCheckin"])
            + plistResponse(["Request": "StartService"])
    }

    private func plistResponse(_ message: [String: Any]) throws -> Data {
        let body = try PropertyListSerialization.data(
            fromPropertyList: message,
            format: .xml,
            options: 0
        )
        var framed = Data()
        var length = UInt32(body.count).bigEndian
        withUnsafeBytes(of: &length) { framed.append(contentsOf: $0) }
        framed.append(body)
        return framed
    }

    private func afcStatusResponse(_ status: AFCStatus) -> Data {
        var packet = Data()
        packet.appendLE(0x4141504c36414643 as UInt64)
        packet.appendLE(48 as UInt64)
        packet.appendLE(48 as UInt64)
        packet.appendLE(1 as UInt64)
        packet.appendLE(1 as UInt64)
        packet.appendLE(status.rawValue)
        return packet
    }

    private func readUInt64LE(_ data: Data, at offset: Int) -> UInt64 {
        (0..<8).reduce(UInt64.zero) { value, index in
            value | (UInt64(data[offset + index]) << (index * 8))
        }
    }
}

private func installIsRejectedWhileOperationIsInProgress(
    _ service: InstallationProxyService
) async -> Bool {
    do {
        try await service.install(packagePath: "/app.ipa")
        return false
    } catch InstallationProxyError.operationInProgress {
        return true
    } catch {
        return false
    }
}

private extension Data {
    mutating func appendLE(_ value: UInt64) {
        var value = value.littleEndian
        Swift.withUnsafeBytes(of: &value) { append(contentsOf: $0) }
    }
}
