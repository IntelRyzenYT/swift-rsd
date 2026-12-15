// Copyright (c) 2026 IntelRyzen
// SPDX-License-Identifier: MPL-2.0

import Foundation

public actor AFCFileHandle {
    /// The device-side path associated with this handle
    public let path: String

    private let service: AFCService
    private let descriptor: UInt64
    private var isClosed = false
    private var operationInProgress = false
    private var operationWaiters: [CheckedContinuation<Void, Never>] = []

    init(service: AFCService, descriptor: UInt64, path: String) {
        self.service = service
        self.descriptor = descriptor
        self.path = path
    }

    /// Reads up to the requested number of bytes from the current file position
    ///
    /// - Parameter count: The maximum number of bytes to read
    /// - Returns: The bytes read, which may be fewer than requested at EOF
    /// - Throws: If the handle is closed or the AFC read fails
    public func read(upToCount count: Int) async throws -> Data {
        await acquireOperation()
        defer { releaseOperation() }
        try ensureOpen()
        return try await service.readFile(descriptor: descriptor, upToCount: count)
    }

    /// Reads from the current position through the end of the file
    ///
    /// - Returns: All remaining file contents
    /// - Throws: If the handle is closed or an AFC read fails
    public func readToEnd() async throws -> Data {
        await acquireOperation()
        defer { releaseOperation() }
        try ensureOpen()
        var contents = Data()
        while true {
            let chunk = try await service.readFile(
                descriptor: descriptor,
                upToCount: AFCService.maximumTransferSize
            )
            guard !chunk.isEmpty else {
                return contents
            }
            contents.append(chunk)
        }
    }

    /// Writes all supplied bytes at the current file position
    ///
    /// - Parameter data: The bytes to write
    /// - Throws: If the handle is closed or an AFC write fails
    public func write(_ data: Data) async throws {
        await acquireOperation()
        defer { releaseOperation() }
        try ensureOpen()
        try await service.writeFile(descriptor: descriptor, data: data)
    }

    /// Gets the current file position
    ///
    /// - Returns: The cursor position in bytes from the start of the file
    /// - Throws: If the handle is closed or AFC cannot retrieve the position
    public func position() async throws -> UInt64 {
        await acquireOperation()
        defer { releaseOperation() }
        try ensureOpen()
        return try await service.filePosition(descriptor: descriptor)
    }

    /// Moves the file cursor
    ///
    /// - Parameters:
    ///   - offset: The signed offset to apply
    ///   - origin: The position from which to apply the offset
    /// - Returns: The resulting cursor position
    /// - Throws: If the handle is closed, the offset is invalid, or AFC fails
    public func seek(to offset: Int64, from origin: AFCSeekOrigin = .start) async throws -> UInt64 {
        await acquireOperation()
        defer { releaseOperation() }
        try ensureOpen()
        return try await service.seekFile(
            descriptor: descriptor,
            offset: offset,
            origin: origin
        )
    }

    /// Sets the file size, truncating or extending the file
    ///
    /// - Parameter size: The new size in bytes
    /// - Throws: If the handle is closed or AFC cannot change the size
    public func setSize(_ size: UInt64) async throws {
        await acquireOperation()
        defer { releaseOperation() }
        try ensureOpen()
        try await service.setFileSize(descriptor: descriptor, size: size)
    }

    /// Applies a shared or exclusive lock, or unlocks the file
    ///
    /// - Parameter operation: The lock operation to perform
    /// - Throws: If the handle is closed or AFC cannot apply the lock
    public func lock(_ operation: AFCFileLockOperation) async throws {
        await acquireOperation()
        defer { releaseOperation() }
        try ensureOpen()
        try await service.lockFile(descriptor: descriptor, operation: operation)
    }

    /// Closes the device-side file descriptor. Repeated calls are harmless
    ///
    /// - Throws: If AFC cannot close the descriptor
    public func close() async throws {
        await acquireOperation()
        defer { releaseOperation() }
        guard !isClosed else { return }
        try await service.closeFile(descriptor: descriptor)
        isClosed = true
    }

    private func ensureOpen() throws {
        guard !isClosed else {
            throw AFCError.fileClosed
        }
    }

    private func acquireOperation() async {
        guard operationInProgress else {
            operationInProgress = true
            return
        }
        await withCheckedContinuation { continuation in
            operationWaiters.append(continuation)
        }
    }

    private func releaseOperation() {
        if operationWaiters.isEmpty {
            operationInProgress = false
        } else {
            operationWaiters.removeFirst().resume()
        }
    }
}
