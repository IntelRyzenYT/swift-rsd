import Testing
import Foundation
@testable import RSDRemoteXPC

@Suite("Tests for RSDRemoteXPC")
class RSDRemoteXPCTests {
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