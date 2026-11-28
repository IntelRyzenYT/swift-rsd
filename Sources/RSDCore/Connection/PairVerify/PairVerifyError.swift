import Foundation

public enum PairVerifyError: Error, Equatable, LocalizedError {
    case pairVerifyFailed
    case malformedResponse
    case malformedResponseDetails(String)
    case unexpectedState(expected: UInt8, actual: UInt8?)
    case invalidPairingFile

    public var errorDescription: String? {
        switch self {
        case .pairVerifyFailed:
            "pair-verify handshake failed"
        case .malformedResponse:
            "got a malformed response"
        case .malformedResponseDetails(let details):
            "got a malformed response: \(details)"
        case .unexpectedState(let expected, let actual):
            if let actual {
                "expected state \(expected), got \(actual)"
            } else {
                "did not receive a state"
            }
        case .invalidPairingFile:
            "the pairing file is invalid"
        }
    }
}

func buildPairVerifyFailedEvent() throws -> Data {
    try JSONSerialization.data(withJSONObject: [
        "event": [
            "_0": [
                "pairVerifyFailed": [:]
            ]
        ]
    ])
}

