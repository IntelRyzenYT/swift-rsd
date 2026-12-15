// Copyright (c) 2026 IntelRyzen
// SPDX-License-Identifier: MPL-2.0

import Foundation

public enum AFCStatus: UInt64, Sendable {
    case success = 0
    case unknownError = 1
    case invalidHeader = 2
    case noResources = 3
    case readError = 4
    case writeError = 5
    case unknownPacketType = 6
    case invalidArgument = 7
    case objectNotFound = 8
    case objectIsDirectory = 9
    case permissionDenied = 10
    case serviceNotConnected = 11
    case timedOut = 12
    case tooMuchData = 13
    case endOfData = 14
    case operationNotSupported = 15
    case objectExists = 16
    case objectBusy = 17
    case noSpaceLeft = 18
    case wouldBlock = 19
    case ioError = 20
    case interrupted = 21
    case inProgress = 22
    case internalError = 23
    case multiplexerError = 30
    case outOfMemory = 31
    case notEnoughData = 32
    case directoryNotEmpty = 33
    case unknownOpcode = 34
    case invalidMagic = 35
    case missingAttribute = 36
}

public enum AFCError: Error, Sendable {
    case invalidPacket
    case invalidPath
    case invalidArgument
    case unexpectedEOF
    case unknownOpcode(UInt64)
    case unknownStatus(UInt64)
    case status(AFCStatus)
    case missingAttribute(String)
    case serviceError(String)
    case fileClosed
}
