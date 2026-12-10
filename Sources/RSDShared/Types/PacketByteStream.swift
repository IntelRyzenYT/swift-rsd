import Foundation

package actor PacketByteStream<T: Packet>: ByteStream {
    private let stream: any ByteStream 
    private var sequenceNumber: Int = 0
    
    package init(wrapping existingStream: any ByteStream, forPacketType: T.Type = T.self) {
        self.stream = existingStream
    }
    
    // MARK: conformance
    package func write(_ data: Data) async throws {
        try await stream.write(data)
    }
    
    // basically an equivalent to receiveRaw(maxLength:) -> Data?
    package func read(maxLength: Int) async throws -> Data? {
        try await stream.read(maxLength: maxLength) 
    }
    
    nonisolated package func close() {
        stream.close()
    }
    
    // MARK: send utils
    
    package func sendRaw(_ data: Data) async throws {
        try await write(data)
    }
    
    package func sendPacket(_ packet: T) async throws {
        try await write(packet.serialize())
    }
    
    // MARK: recv utils
    
    package func receivePacket() async throws -> T {
        let header = try await readExactly(exactLength: T.headerLength)
        let length = try T.lengthFromHeader(header: header)
        
        let body = try await readExactly(exactLength: length)
        
        return try T(from: header + body)
    }
    
}

// SwiftyJSON support

import SwiftyJSON

extension PacketByteStream {
    package func sendPlain(_ json: JSON) async throws {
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
    package func sendEncrypted(_ ciphertext: Data) async throws {
        let envelope = try wrapInEncryptedEnvelope(
            ciphertext,
            sequenceNumber: sequenceNumber
        )
        
        let packet = T(contents: envelope)
        try await self.sendPacket(packet)
        sequenceNumber += 1
    }
    
    package func sendPlain(_ plaintext: Data) async throws {
        let envelope = try wrapInEnvelope(
            plaintext,
            sequenceNumber: sequenceNumber
        )
        
        let packet = T(contents: envelope)
        try await self.sendPacket(packet)
        sequenceNumber += 1
    }
}

extension PacketByteStream where T == CDTunnelPacket {
    package func sendPlain(_ plaintext: Data) async throws {
        let packet = T(contents: plaintext)
        defer { sequenceNumber += 1 }
        try await self.sendPacket(packet)
    }
}