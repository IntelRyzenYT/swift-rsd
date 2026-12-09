import Foundation

package struct CDTunnelPacket: Packet, Sendable {
    package enum ParsingError: LocalizedError {
        case invalidMagic
        case exceedsMaxLength
        case tooSmall

        package var errorDescription: String? {
            switch self {
            case .invalidMagic:
                "The CDTunnel magic was invalid."
            case .exceedsMaxLength:
                "The CDTunnel payload exceeds the maximum length."
            case .tooSmall:
                "The CDTunnel packet's size is too low."
            }
        }
    }

    package var magic: Data
    package var length: UInt16
    package var content: Data

    package func serialize() -> Data {
        var frame = Data(capacity: magic.count + 2 + content.count)
        frame.append(magic)

        var bigEndianLength = length.bigEndian
        withUnsafeBytes(of: &bigEndianLength) {
            frame.append(contentsOf: $0)
        }

        frame.append(content)
        return frame
    }

    package static var headerLength: Int {
        RSDConstants.cdTunnelMagic.count + 2
    }

    package static func lengthFromHeader(header: Data) throws -> Int {
        let magicCount = RSDConstants.cdTunnelMagic.count

        guard header.count >= headerLength else {
            throw ParsingError.tooSmall
        }

        guard header.starts(with: RSDConstants.cdTunnelMagic) else {
            throw ParsingError.invalidMagic
        }

        return Int((UInt16(header[magicCount]) << 8) | UInt16(header[magicCount + 1]))
    }

    package init(from packetData: Data) throws {
        let expectedMagic = RSDConstants.cdTunnelMagic
        let expectedMagicLength = expectedMagic.count
        let packetHeaderLength = Self.headerLength

        guard packetData.count >= packetHeaderLength else {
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

        let payloadStart = start + packetHeaderLength
        let payloadEnd = payloadStart + Int(length)

        guard payloadEnd <= packetData.endIndex else {
            throw ParsingError.exceedsMaxLength
        }

        self.magic = Data(magic)
        self.length = length
        self.content = Data(packetData[payloadStart..<payloadEnd])
    }

    package init(contents: Data) {
        self.magic = RSDConstants.cdTunnelMagic
        self.length = UInt16(contents.count)
        self.content = contents
    }

    package init(length: UInt16, content: Data) {
        self.magic = RSDConstants.cdTunnelMagic
        self.length = length
        self.content = content
    }
}