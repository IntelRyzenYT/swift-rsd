import Foundation
import RSDShared

package enum RemoteXPCValue: Equatable, Sendable {
    case null
    case bool(Bool)
    case int64(Int64)
    case uint64(UInt64)
    case double(Double)
    case date(Date)
    case data(Data)
    case string(String)
    case uuid(UUID)
    case array([RemoteXPCValue])
    case dictionary([String: RemoteXPCValue])
}

package struct RemoteXPCFlags: OptionSet {
    package let rawValue: UInt32
    
    package init(rawValue: UInt32) {
        self.rawValue = rawValue
    }
    
    package static let alwaysSet = RemoteXPCFlags(rawValue: 0x00000001)
    package static let dataFlag = RemoteXPCFlags(rawValue: 0x00000100)
    package static let wantingReply = RemoteXPCFlags(rawValue: 0x00010000)
    package static let reply = RemoteXPCFlags(rawValue: 0x00020000) 
    package static let rootChannelTerminator = RemoteXPCFlags(rawValue: 0x00000201)
    package static let initHandshake = RemoteXPCFlags(rawValue: 0x00400000)
}

