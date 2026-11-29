import Testing
import Foundation
@testable import RSDRemoteXPC

@Suite("Tests for RSDRemoteXPC")
class RSDRemoteXPCTests {
    @Test
    func initialHandshakeUsesRSDFrameOrder() throws {
        let preface = Data("PRI * HTTP/2.0\r\n\r\nSM\r\n\r\n".utf8)
        let initialHandshake = RemoteXPC.initialHandshakeData()
        #expect(initialHandshake.starts(with: preface))
        var data = Data(initialHandshake.dropFirst(preface.count))
        var frames: [HTTP2Frame] = []

        while let (frame, consumed) = try HTTP2Frame.deserialize(from: data) {
            frames.append(frame)
            data.removeFirst(consumed)
        }

        #expect(data.isEmpty)
        #expect(frames.map(\.type) == [
            .settings, .windowUpdate, .headers, .data, .headers, .data, .data
        ])
        #expect(frames.map(\.streamID) == [0, 0, 1, 1, 3, 3, 1])
        #expect(frames[0].payload == Data([
            0x00, 0x03, 0x00, 0x00, 0x00, 0x64,
            0x00, 0x04, 0x00, 0x10, 0x00, 0x00
        ]))
        #expect(frames[1].payload == Data([0x00, 0x0F, 0x00, 0x01]))
        #expect(frames[2].payload.isEmpty)
        #expect(frames[4].payload.isEmpty)

        let (rootFlags, rootID, rootBody) = try RemoteXPCCodec.decodeMessage(frames[3].payload)
        #expect(rootFlags == [.alwaysSet])
        #expect(rootID == 1)
        #expect(rootBody == .dictionary([:]))

        let (replyFlags, replyID, replyBody) = try RemoteXPCCodec.decodeMessage(frames[5].payload)
        #expect(replyFlags == [.alwaysSet, .initHandshake])
        #expect(replyID == 1)
        #expect(replyBody == nil)

        let (termFlags, termID, termBody) = try RemoteXPCCodec.decodeMessage(frames[6].payload)
        #expect(termFlags == .rootChannelTerminator)
        #expect(termID == 1)
        #expect(termBody == nil)
    }

    @Test
    func containerEncodingMatchesIdeviceLengthPrefixedObjects() throws {
        let dictionary: RemoteXPCValue = .dictionary(["x": .bool(true)])
        let dictionaryBytes = RemoteXPCCodec.encodeObjectRoot(dictionary)
        #expect(Array(dictionaryBytes[8..<16]) == [
            0x00, 0xF0, 0x00, 0x00, 0x10, 0x00, 0x00, 0x00
        ])
        #expect(try RemoteXPCCodec.decodeObjectRoot(dictionaryBytes) == dictionary)

        let referenceEncoding = Data([
            0x42, 0x37, 0x13, 0x42, 0x05, 0x00, 0x00, 0x00,
            0x00, 0xF0, 0x00, 0x00, 0x10, 0x00, 0x00, 0x00,
            0x01, 0x00, 0x00, 0x00, 0x78, 0x00, 0x00, 0x00,
            0x00, 0x20, 0x00, 0x00, 0x01, 0x00, 0x00, 0x00
        ])
        #expect(try RemoteXPCCodec.decodeObjectRoot(referenceEncoding) == dictionary)

        let array = RemoteXPCCodec.encodeObjectRoot(.array([.bool(true)]))
        #expect(Array(array[8..<16]) == [
            0x00, 0xE0, 0x00, 0x00, 0x0C, 0x00, 0x00, 0x00
        ])
        #expect(try RemoteXPCCodec.decodeObjectRoot(array) == .array([.bool(true)]))
    }

    @Test
    func decodeMessagesBuffersPartialAndMultipleXPCMessages() throws {
        let first = RemoteXPCCodec.encodeMessage(.string("first"), messageID: 1)
        let second = RemoteXPCCodec.encodeMessage(.string("second"), messageID: 3)
        var buffer = Data(first.prefix(12))

        #expect(try RemoteXPCCodec.decodeMessages(from: &buffer).isEmpty)
        #expect(buffer == Data(first.prefix(12)))

        buffer.append(first.dropFirst(12))
        buffer.append(second)
        let messages = try RemoteXPCCodec.decodeMessages(from: &buffer)

        #expect(messages.count == 2)
        #expect(messages[0].messageID == 1)
        #expect(messages[0].body == .string("first"))
        #expect(messages[1].messageID == 3)
        #expect(messages[1].body == .string("second"))
        #expect(buffer.isEmpty)
    }

    @Test
    func rsdPeerHandshakeCarriesHostIdentityAndProtocolProperties() throws {
        let uuid = UUID(uuidString: "2BE6E510-0325-4365-923E-B14C6F57DB3A")!
        let expected: RemoteXPCValue = .dictionary([
            "MessageType": .string("Handshake"),
            "MessagingProtocolVersion": .uint64(7),
            "UUID": .uuid(uuid),
            "Properties": .dictionary([
                "RemoteXPCVersionFlags": .uint64(0x0100_0000_0000_0006),
                "SensitivePropertiesVisible": .bool(true)
            ]),
            "Services": .dictionary([:])
        ])

        #expect(RemoteXPC.rsdPeerHandshake(uuid: uuid) == expected)

        let message = RemoteXPC.rsdPeerHandshakeMessage(uuid: uuid)
        let (flags, messageID, body) = try RemoteXPCCodec.decodeMessage(message)
        #expect(flags == [.alwaysSet, .dataFlag])
        #expect(messageID == 1)
        #expect(body == expected)
    }

    @Test
    func encodeIntValue() throws {
        let message = RemoteXPCCodec.encodeMessage(.int64(24), messageID: 0)
        let (flags, messageID, value) = try RemoteXPCCodec.decodeMessage(message)
        
        #expect(flags == [.alwaysSet])
        #expect(messageID == 0)
        #expect(value == .int64(24))
    }
    
    @Test
    func encodeArrayValue() throws {
        let message = RemoteXPCCodec.encodeMessage(.array([
            .bool(true),
            .int64(42)
        ]), messageID: 0)
        let (flags, messageID, value) = try RemoteXPCCodec.decodeMessage(message)
        
        #expect(flags == [.alwaysSet])
        #expect(messageID == 0)
        #expect(value == .array([
            .bool(true),
            .int64(42)
        ]))
    }
    
    @Test
    func encodeStringValue() throws {
        let message = RemoteXPCCodec.encodeMessage(.string("Hello, World!"), messageID: 0)
        let (flags, messageID, value) = try RemoteXPCCodec.decodeMessage(message)
        
        #expect(flags == [.alwaysSet])
        #expect(messageID == 0)
        #expect(value == .string("Hello, World!"))
    }
    
    @Test
    func encodeDictValue() throws {
        let message = RemoteXPCCodec.encodeMessage(.dictionary(["hi":.string("bye")]), messageID: 0)
        let (flags, messageID, value) = try RemoteXPCCodec.decodeMessage(message)
        
        #expect(flags == [.alwaysSet])
        #expect(messageID == 0)
        #expect(value == .dictionary(["hi":.string("bye")]))
    }
}