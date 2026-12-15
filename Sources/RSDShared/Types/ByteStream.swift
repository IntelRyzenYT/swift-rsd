// Copyright (c) 2026 IntelRyzen
// SPDX-License-Identifier: MPL-2.0

import Foundation
import Sock

public protocol ByteStream: RawIPTransport, Sendable {
    /// Reads up to the requested number of bytes
    ///
    /// - Parameter maxLength: The maximum number of bytes to return
    /// - Returns: The bytes read, or `nil` when the stream reaches EOF
    /// - Throws: If reading from the stream fails
    func read(maxLength: Int) async throws -> Data?

    /// Writes all supplied bytes to the stream
    ///
    /// - Parameter data: The bytes to write
    /// - Throws: If writing to the stream fails
    func write(_ data: Data) async throws

    /// Closes the stream
    func close()
}

extension ByteStream {
    /// Reads up to 65,536 bytes from the stream
    public func read() async throws -> Data? {
        return try await read(maxLength: 65536)
    }

    /// Reads exactly the requested number of bytes
    ///
    /// - Parameter exactLength: The number of bytes to read
    /// - Returns: The bytes read
    /// - Throws: `RSDError.unexpectedEOF` if the stream ends before enough bytes arrive
    public func readExactly(exactLength: Int) async throws -> Data {
        var chunks = Data()
        var remaining = 0
        
        while chunks.count < exactLength {
            remaining = exactLength - chunks.count
            
            guard let chunk = try await read(maxLength: remaining), !chunk.isEmpty else {
                throw RSDError.unexpectedEOF
            }
            
            chunks.append(chunk)
        }
        
        return chunks
    }
}