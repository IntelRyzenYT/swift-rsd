// Copyright (c) 2026 IntelRyzen
// SPDX-License-Identifier: MPL-2.0

import Foundation

public enum RSDError: Error {
    case invalidState(_ message: String)
    case serviceNotFound(_ service: String)
    case unexpectedEOF
}