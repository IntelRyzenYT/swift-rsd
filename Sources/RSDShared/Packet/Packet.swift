// Copyright (c) 2026 IntelRyzen
// SPDX-License-Identifier: MPL-2.0

import Foundation

@_spi(Package) public protocol Packet: Sendable {
    func serialize() -> Data
    static var headerLength: Int { get }
    static func lengthFromHeader(header: Data) throws -> Int
    init(from packetData: Data) throws
    init(contents: Data)
}