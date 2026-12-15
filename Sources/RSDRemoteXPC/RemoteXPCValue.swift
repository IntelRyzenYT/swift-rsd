// Copyright (c) 2026 IntelRyzen
// SPDX-License-Identifier: MPL-2.0

import Foundation
@_spi(Package) import RSDShared

@_spi(Package) public enum RemoteXPCValue: Equatable, Sendable {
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

@_spi(Package) public struct RemoteXPCFlags: OptionSet, Sendable {
    @_spi(Package) public let rawValue: UInt32
    
    @_spi(Package) public init(rawValue: UInt32) {
        self.rawValue = rawValue
    }
    
    @_spi(Package) public static let alwaysSet = RemoteXPCFlags(rawValue: 0x00000001)
    @_spi(Package) public static let dataFlag = RemoteXPCFlags(rawValue: 0x00000100)
    @_spi(Package) public static let wantingReply = RemoteXPCFlags(rawValue: 0x00010000)
    @_spi(Package) public static let reply = RemoteXPCFlags(rawValue: 0x00020000)
    @_spi(Package) public static let rootChannelTerminator = RemoteXPCFlags(rawValue: 0x00000201)
    @_spi(Package) public static let initHandshake = RemoteXPCFlags(rawValue: 0x00400000)
}

