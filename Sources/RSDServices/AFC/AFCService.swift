import Foundation
import RSDCore
@_spi(Package) import RSDShared

public actor AFCService: RemoteService {
    public static let serviceName = "com.apple.afc.shim.remote"

    static let maximumTransferSize = 1024 * 1024

    private let stream: any ByteStream
    private var packetNumber: UInt64 = 0
    private var operationInProgress = false
    private var operationWaiters: [CheckedContinuation<Void, Never>] = []
    
    public init(stream: any ByteStream) async throws {
        try await self.init(stream: stream, shouldCheckin: true)
    }

    public init(stream: any ByteStream, shouldCheckin: Bool) async throws {
        self.stream = stream
        if shouldCheckin { try await checkIn() }
    }

    public nonisolated func close() {
        stream.close()
    }

    public func listDirectory(at path: String) async throws -> [String] {
        let response = try await sendOperation(
            .readDirectory,
            headerPayload: try pathData(path)
        )
        return response.payload
            .split(separator: 0, omittingEmptySubsequences: true)
            .map { String(decoding: $0, as: UTF8.self) }
    }

    public func makeDirectory(at path: String) async throws {
        _ = try await sendOperation(.makeDirectory, headerPayload: try pathData(path))
    }

    public func removeItem(at path: String, recursively: Bool = false) async throws {
        let operation: AFCOperation = recursively ? .removePathAndContents : .removePath
        _ = try await sendOperation(operation, headerPayload: try pathData(path))
    }

    public func renameItem(at source: String, to destination: String) async throws {
        var headerPayload = try pathData(source)
        headerPayload.append(0)
        headerPayload.append(try pathData(destination))
        headerPayload.append(0)
        _ = try await sendOperation(.renamePath, headerPayload: headerPayload)
    }

    public func makeLink(
        at path: String,
        pointingTo target: String,
        type: AFCLinkType
    ) async throws {
        var headerPayload = Data()
        headerPayload.appendLE(type.rawValue)
        headerPayload.append(try pathData(target))
        headerPayload.append(0)
        headerPayload.append(try pathData(path))
        headerPayload.append(0)
        _ = try await sendOperation(.makeLink, headerPayload: headerPayload)
    }

    public func fileInfo(at path: String) async throws -> [String: String] {
        let response = try await sendOperation(.getFileInfo, headerPayload: try pathData(path))
        return try Self.parseKeyValues(response.payload)
    }

    public func deviceInfo() async throws -> [String: String] {
        let response = try await sendOperation(.getDeviceInfo)
        return try Self.parseKeyValues(response.payload)
    }

    public func connectionInfo() async throws -> [String: String] {
        let response = try await sendOperation(.getConnectionInfo)
        return try Self.parseKeyValues(response.payload)
    }

    public func fileHash(at path: String) async throws -> Data {
        let response = try await sendOperation(.getFileHash, headerPayload: try pathData(path))
        return response.payload
    }

    public func setModificationTime(at path: String, nanosecondsSinceEpoch: UInt64) async throws {
        var headerPayload = Data()
        headerPayload.appendLE(nanosecondsSinceEpoch)
        headerPayload.append(try pathData(path))
        _ = try await sendOperation(.setFileTime, headerPayload: headerPayload)
    }

    public func openFile(
        at path: String,
        mode: AFCFileOpenMode = .readOnly
    ) async throws -> AFCFileHandle {
        var headerPayload = Data()
        headerPayload.appendLE(mode.rawValue)
        headerPayload.append(try pathData(path))
        let response = try await sendOperation(.fileOpen, headerPayload: headerPayload)
        guard response.operation == .fileOpenResult,
              response.headerPayload.count >= 8 else {
            throw AFCError.invalidPacket
        }
        let descriptor = response.headerPayload.readUInt64LE(at: 0)
        return AFCFileHandle(service: self, descriptor: descriptor, path: path)
    }

    func readFile(descriptor: UInt64, upToCount count: Int) async throws -> Data {
        guard count >= 0 else {
            throw AFCError.invalidArgument
        }
        guard count > 0 else {
            return Data()
        }

        var headerPayload = Data()
        headerPayload.appendLE(descriptor)
        headerPayload.appendLE(UInt64(min(count, Self.maximumTransferSize)))

        do {
            return try await sendOperation(.read, headerPayload: headerPayload).payload
        } catch AFCError.status(.endOfData) {
            return Data()
        }
    }

    func writeFile(descriptor: UInt64, data: Data) async throws {
        for start in stride(from: 0, to: data.count, by: Self.maximumTransferSize) {
            let end = min(start + Self.maximumTransferSize, data.count)
            var headerPayload = Data()
            headerPayload.appendLE(descriptor)
            _ = try await sendOperation(
                .write,
                headerPayload: headerPayload,
                payload: data.subdata(in: start..<end)
            )
        }
    }

    func filePosition(descriptor: UInt64) async throws -> UInt64 {
        var headerPayload = Data()
        headerPayload.appendLE(descriptor)
        let response = try await sendOperation(.fileTell, headerPayload: headerPayload)
        guard response.operation == .fileTellResult,
              response.headerPayload.count >= 8 else {
            throw AFCError.invalidPacket
        }
        return response.headerPayload.readUInt64LE(at: 0)
    }

    func seekFile(
        descriptor: UInt64,
        offset: Int64,
        origin: AFCSeekOrigin
    ) async throws -> UInt64 {
        if origin == .start && offset < 0 {
            throw AFCError.invalidArgument
        }
        var headerPayload = Data()
        headerPayload.appendLE(descriptor)
        headerPayload.appendLE(origin.rawValue)
        headerPayload.appendLE(UInt64(bitPattern: offset))
        _ = try await sendOperation(.fileSeek, headerPayload: headerPayload)
        return try await filePosition(descriptor: descriptor)
    }

    func setFileSize(descriptor: UInt64, size: UInt64) async throws {
        var headerPayload = Data()
        headerPayload.appendLE(descriptor)
        headerPayload.appendLE(size)
        _ = try await sendOperation(.fileSetSize, headerPayload: headerPayload)
    }

    func lockFile(
        descriptor: UInt64,
        operation: AFCFileLockOperation
    ) async throws {
        var headerPayload = Data()
        headerPayload.appendLE(descriptor)
        headerPayload.appendLE(operation.rawValue)
        _ = try await sendOperation(.fileLock, headerPayload: headerPayload)
    }

    func closeFile(descriptor: UInt64) async throws {
        var headerPayload = Data()
        headerPayload.appendLE(descriptor)
        _ = try await sendOperation(.fileClose, headerPayload: headerPayload)
    }

    private func sendOperation(
        _ operation: AFCOperation,
        headerPayload: Data = Data(),
        payload: Data = Data()
    ) async throws -> AFCPacket {
        await acquireOperation()
        defer { releaseOperation() }

        let packet = AFCPacket(
            packetNumber: packetNumber,
            operation: operation,
            headerPayload: headerPayload,
            payload: payload
        )
        packetNumber &+= 1
        try await stream.write(packet.serialized())

        let response = try await AFCPacket.read(from: stream)
        guard response.operation == .status else {
            return response
        }
        guard response.headerPayload.count >= 8 else {
            throw AFCError.invalidPacket
        }
        let statusCode = response.headerPayload.readUInt64LE(at: 0)
        guard let status = AFCStatus(rawValue: statusCode) else {
            throw AFCError.unknownStatus(statusCode)
        }
        guard status == .success else {
            throw AFCError.status(status)
        }
        return response
    }

    private func checkIn() async throws {
        let response = try await requestPlist([
            "Label": "",
            "ProtocolVersion": "2",
            "Request": "RSDCheckin",
        ])
        try checkForServiceError(in: response)
        guard response["Request"] as? String == "RSDCheckin" else {
            throw AFCError.invalidPacket
        }

        let startService = try await receivePlist()
        try checkForServiceError(in: startService)
        guard startService["Request"] as? String == "StartService" else {
            throw AFCError.invalidPacket
        }
    }

    private func requestPlist(_ message: [String: String]) async throws -> [String: Any] {
        let body = try PropertyListSerialization.data(fromPropertyList: message, format: .xml, options: 0)
        var packet = Data()
        packet.appendBE(UInt32(body.count))
        packet.append(body)
        try await stream.write(packet)
        return try await receivePlist()
    }

    private func receivePlist() async throws -> [String: Any] {
        let header = try await stream.readExactly(exactLength: 4)
        let length = header.reduce(0) { ($0 << 8) | Int($1) }
        guard length > 0, length <= 1 * 1024 * 1024 else {
            throw AFCError.invalidPacket
        }
        let body = try await stream.readExactly(exactLength: length)
        guard let response = try PropertyListSerialization.propertyList(from: body, format: nil) as? [String: Any] else {
            throw AFCError.invalidPacket
        }
        return response
    }

    private func checkForServiceError(in response: [String: Any]) throws {
        if let error = response["Error"] as? String {
            throw AFCError.serviceError(error)
        }
    }

    private func pathData(_ path: String) throws -> Data {
        guard !path.utf8.contains(0) else {
            throw AFCError.invalidPath
        }
        return Data(path.utf8)
    }

    private static func parseKeyValues(_ payload: Data) throws -> [String: String] {
        let values = payload
            .split(separator: 0, omittingEmptySubsequences: true)
            .map { String(decoding: $0, as: UTF8.self) }
        guard values.count.isMultiple(of: 2) else {
            throw AFCError.invalidPacket
        }

        var result: [String: String] = [:]
        for index in stride(from: 0, to: values.count, by: 2) {
            result[values[index]] = values[index + 1]
        }
        return result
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
