import Foundation

public enum DeviceConnectionError: Error {
    case invalidState(_ message: String)
}