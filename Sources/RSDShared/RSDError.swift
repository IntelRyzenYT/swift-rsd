import Foundation

public enum RSDError: Error {
    case invalidState(_ message: String)
    case serviceNotFound(_ service: String)
    case unexpectedEOF
}