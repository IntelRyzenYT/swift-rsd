// Copyright (c) 2026 IntelRyzen
// SPDX-License-Identifier: MPL-2.0

import Foundation

public struct RSDServiceInfo: Sendable {
    public let serviceName: String
    public let port: UInt16
    public let usesRemoteXPC: Bool
}