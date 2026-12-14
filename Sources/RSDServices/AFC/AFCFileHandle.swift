import Foundation

public actor AFCFileHandle {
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

    public func read(upToCount count: Int) async throws -> Data {
        await acquireOperation()
        defer { releaseOperation() }
        try ensureOpen()
        return try await service.readFile(descriptor: descriptor, upToCount: count)
    }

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

    public func write(_ data: Data) async throws {
        await acquireOperation()
        defer { releaseOperation() }
        try ensureOpen()
        try await service.writeFile(descriptor: descriptor, data: data)
    }

    public func position() async throws -> UInt64 {
        await acquireOperation()
        defer { releaseOperation() }
        try ensureOpen()
        return try await service.filePosition(descriptor: descriptor)
    }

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

    public func setSize(_ size: UInt64) async throws {
        await acquireOperation()
        defer { releaseOperation() }
        try ensureOpen()
        try await service.setFileSize(descriptor: descriptor, size: size)
    }

    public func lock(_ operation: AFCFileLockOperation) async throws {
        await acquireOperation()
        defer { releaseOperation() }
        try ensureOpen()
        try await service.lockFile(descriptor: descriptor, operation: operation)
    }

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
