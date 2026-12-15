// Copyright (c) 2026 IntelRyzen
// SPDX-License-Identifier: MPL-2.0

import Foundation

@_spi(Package) public struct RPPairingPacket: Packet, Sendable {
    public enum ParsingError: LocalizedError {
        case invalidMagic
        case exceedsMaxLength
        case tooSmall
        
        public var errorDescription: String? {
            switch self {
            case .invalidMagic:
                 "The RPPairing magic was invalid."
            case .exceedsMaxLength:
                "The RPPairing payload exceeds the maximum length"
            case .tooSmall:
                "The RPPairing packet's size is too low."
            }
        }
    }
    public var magic: Data
    public var length: UInt16
    public var contents: Data
    
    public func serialize() -> Data {
        var frame = Data(capacity: magic.count + 2 + contents.count)
        frame.append(magic)
        var bigEndianLength = length.bigEndian
        withUnsafeBytes(of: &bigEndianLength) { frame.append(contentsOf: $0) }
        frame.append(contents)
        
        return frame
    }
    
    @_spi(Package) public static var headerLength: Int {
        RSDConstants.rppairingPacketHeaderMaxLength
    }

    public static func lengthFromHeader(header: Data) throws -> Int {
        let magicCount = RSDConstants.rppairingMagic.count
        guard header.count >= magicCount + 2 else {
            throw ParsingError.tooSmall
        }
        guard header.starts(with: RSDConstants.rppairingMagic) else {
            throw ParsingError.invalidMagic
        }
        
        return Int((UInt16(header[magicCount]) << 8) | UInt16(header[magicCount + 1]))
    }
    
    public init(from packetData: Data) throws {
        let expectedMagic = RSDConstants.rppairingMagic
        let expectedMagicLength = expectedMagic.count
        let headerLength = expectedMagicLength + 2
        
        guard packetData.count >= headerLength else {
            throw ParsingError.tooSmall
        }
        
        let start = packetData.startIndex
        let magic = packetData[start..<(start + expectedMagicLength)]
        guard Data(magic) == expectedMagic else {
            throw ParsingError.invalidMagic
        }

        let lengthOffset = start + expectedMagicLength
        let length = (UInt16(packetData[lengthOffset]) << 8)
            | UInt16(packetData[lengthOffset + 1])
        let payloadStart = start + headerLength
        let payloadEnd = payloadStart + Int(length)
        guard payloadEnd <= packetData.endIndex else {
            throw ParsingError.exceedsMaxLength
        }

        self.magic = Data(magic)
        self.length = length
        self.contents = Data(packetData[payloadStart..<payloadEnd])
    }
    
    public init(contents: Data) {
        self.magic = RSDConstants.rppairingMagic
        self.length = UInt16(contents.count)
        self.contents = contents
    }
}
