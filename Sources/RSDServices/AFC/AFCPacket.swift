// Copyright (c) 2026 IntelRyzen
// SPDX-License-Identifier: MPL-2.0

import Foundation
@_spi(Package) import RSDShared

enum AFCOperation: UInt64, Sendable {
    case status = 0x01
    case data = 0x02
    case readDirectory = 0x03
    case removePath = 0x08
    case makeDirectory = 0x09
    case getFileInfo = 0x0A
    case getDeviceInfo = 0x0B
    case fileOpen = 0x0D
    case fileOpenResult = 0x0E
    case read = 0x0F
    case write = 0x10
    case fileSeek = 0x11
    case fileTell = 0x12
    case fileTellResult = 0x13
    case fileClose = 0x14
    case fileSetSize = 0x15
    case getConnectionInfo = 0x16
    case renamePath = 0x18
    case fileLock = 0x1B
    case makeLink = 0x1C
    case getFileHash = 0x1D
    case setFileTime = 0x1E
    case removePathAndContents = 0x22
}

public enum AFCFileOpenMode: UInt64, Sendable {
    case readOnly = 1
    case readWrite = 2
    case writeOnly = 3
    case writeTruncate = 4
    case append = 5
    case readAppend = 6
}

public enum AFCSeekOrigin: UInt64, Sendable {
    case start = 0
    case current = 1
    case end = 2
}

public enum AFCLinkType: UInt64, Sendable {
    case hardLink = 1
    case symbolicLink = 2
}

public enum AFCFileLockOperation: UInt64, Sendable {
    case shared = 5
    case exclusive = 6
    case unlock = 12
}

struct AFCPacket: Sendable {
    private static let magic: UInt64 = 0x4141504c36414643
    private static let headerLength = 40
    private static let maximumPacketLength = 64 * 1024 * 1024

    let packetNumber: UInt64
    let operation: AFCOperation
    let headerPayload: Data
    let payload: Data

    func serialized() -> Data {
        var packet = Data()
        let headerSize = Self.headerLength + headerPayload.count
        let totalSize = headerSize + payload.count
        packet.reserveCapacity(totalSize)
        packet.appendLE(Self.magic)
        packet.appendLE(UInt64(totalSize))
        packet.appendLE(UInt64(headerSize))
        packet.appendLE(packetNumber)
        packet.appendLE(operation.rawValue)
        packet.append(headerPayload)
        packet.append(payload)
        return packet
    }

    static func read(from stream: any ByteStream) async throws -> AFCPacket {
        let header = try await stream.readExactly(exactLength: headerLength)
        guard header.readUInt64LE(at: 0) == magic else {
            throw AFCError.invalidPacket
        }

        let totalLength = header.readUInt64LE(at: 8)
        let headerLength = header.readUInt64LE(at: 16)
        guard totalLength >= UInt64(Self.headerLength),
              totalLength <= UInt64(maximumPacketLength),
              headerLength >= UInt64(Self.headerLength),
              headerLength <= totalLength else {
            throw AFCError.invalidPacket
        }

        guard let operation = AFCOperation(rawValue: header.readUInt64LE(at: 32)) else {
            throw AFCError.unknownOpcode(header.readUInt64LE(at: 32))
        }

        let remainder = try await stream.readExactly(exactLength: Int(totalLength) - Self.headerLength)
        let headerPayloadLength = Int(headerLength) - Self.headerLength
        let headerPayload = Data(remainder.prefix(headerPayloadLength))
        let payload = Data(remainder.dropFirst(headerPayloadLength))

        return AFCPacket(
            packetNumber: header.readUInt64LE(at: 24),
            operation: operation,
            headerPayload: headerPayload,
            payload: payload
        )
    }
}
