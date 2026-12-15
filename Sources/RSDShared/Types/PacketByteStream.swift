// Copyright (c) 2026 IntelRyzen
// SPDX-License-Identifier: MPL-2.0

import Foundation

@_spi(Package) public actor PacketByteStream<T: Packet>: ByteStream {
    private let stream: any ByteStream 
    private var sequenceNumber: Int = 0
    
    @_spi(Package) public init(wrapping existingStream: any ByteStream, forPacketType: T.Type = T.self) {
        self.stream = existingStream
    }
    
    // MARK: conformance
    @_spi(Package) public func write(_ data: Data) async throws {
        try await stream.write(data)
    }
    
    // basically an equivalent to receiveRaw(maxLength:) -> Data?
    @_spi(Package) public func read(maxLength: Int) async throws -> Data? {
        try await stream.read(maxLength: maxLength) 
    }
    
    @_spi(Package) nonisolated public func close() {
        stream.close()
    }
    
    // MARK: send utils
    
    @_spi(Package) public func sendRaw(_ data: Data) async throws {
        try await write(data)
    }
    
    @_spi(Package) public func sendPacket(_ packet: T) async throws {
        try await write(packet.serialize())
    }
    
    // MARK: recv utils
    
    @_spi(Package) public func receivePacket() async throws -> T {
        let header = try await readExactly(exactLength: T.headerLength)
        let length = try T.lengthFromHeader(header: header)
        
        let body = try await readExactly(exactLength: length)
        
        return try T(from: header + body)
    }
    
}

// SwiftyJSON support

import SwiftyJSON

extension PacketByteStream {
    @_spi(Package) public func sendPlain(_ json: JSON) async throws {
        let envelope = try wrapInEnvelope(
            json,
            sequenceNumber: sequenceNumber
        )
        
        let envelopeData = try envelope.rawData()

        let packet = T(contents: envelopeData)
        try await self.sendPacket(packet)
        sequenceNumber += 1
    }
}

// RPPairing

extension PacketByteStream where T == RPPairingPacket {
    @_spi(Package) public func sendEncrypted(_ ciphertext: Data) async throws {
        let envelope = try wrapInEncryptedEnvelope(
            ciphertext,
            sequenceNumber: sequenceNumber
        )
        
        let packet = T(contents: envelope)
        try await self.sendPacket(packet)
        sequenceNumber += 1
    }
    
    @_spi(Package) public func sendPlain(_ plaintext: Data, originatedBy origin: String = "host") async throws {
        let envelope = try wrapInEnvelope(
            plaintext,
            sequenceNumber: sequenceNumber,
            originatedBy: origin
        )
        
        let packet = T(contents: envelope)
        try await self.sendPacket(packet)
        sequenceNumber += 1
    }
}

extension PacketByteStream where T == CDTunnelPacket {
    @_spi(Package) public func sendPlain(_ plaintext: Data) async throws {
        let packet = T(contents: plaintext)
        defer { sequenceNumber += 1 }
        try await self.sendPacket(packet)
    }
}