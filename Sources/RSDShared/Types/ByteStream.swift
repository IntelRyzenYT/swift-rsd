import Foundation
import Sock

public protocol ByteStream: RawIPTransport, Sendable {
    func read(maxLength: Int) async throws -> Data?
    func write(_ data: Data) async throws
    func close()
}

extension ByteStream {
    public func read() async throws -> Data? {
        return try await read(maxLength: 65536)
    }
    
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