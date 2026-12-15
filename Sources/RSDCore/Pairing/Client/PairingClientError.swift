// Copyright (c) 2026 IntelRyzen
// SPDX-License-Identifier: MPL-2.0

import Foundation

enum PairingClientError: LocalizedError {
    case badResponse(Data?)
    case pairVerifyFailed
    case alreadyConnecting
    case unexpectedEOF
    case invalidState(expected: UInt8, got: UInt8?)
    
    var errorDescription: String? {
        switch self {
        case .badResponse(let d):
            "The device responded with a bad response: \(String(describing: d))"
        case .pairVerifyFailed:
            "Pair-Verify failed!"
        case .alreadyConnecting:
            "The device is already connecting."
        case .unexpectedEOF:
            "Unexpected EOF"
        case .invalidState(let expected, let actual):
            "Invalid state: Expected \(expected), got: \(String(describing: actual))"
        }
    }
}