import Foundation

extension Data {
    mutating func appendLE<T: FixedWidthInteger>(_ value: T) {
        var le = value.littleEndian
        Swift.withUnsafeBytes(of: &le) { append(contentsOf: $0) }
    }
    
    mutating func padTo4Bytes() {
        let rem = count % 4
        if rem != 0 {
            append(contentsOf: repeatElement(UInt8(0), count: 4 - rem))
        }
    }
    
    func readLE<T: FixedWidthInteger>(at cursor: inout Int) throws -> T {
        let size = MemoryLayout<T>.size
        guard cursor + size <= count else { throw NSError(domain: "com.intelryzen.rsd", code: -1) }
        let val = subdata(in: cursor..<(cursor + size)).withUnsafeBytes {
            $0.loadUnaligned(as: T.self)
        }
        cursor += size
        return T(littleEndian: val)
    }
    
    func readBytes(count length: Int, at cursor: inout Int) throws -> Data {
        guard cursor + length <= count else { throw NSError(domain: "com.intelryzen.rsd", code: -1) }
        let slice = subdata(in: cursor..<(cursor + length))
        cursor += length
        return slice
    }
    
    func readNullTerminatedString(at cursor: inout Int) throws -> String {
        guard let nullIdx = self[cursor...].firstIndex(of: 0x00) else {
            throw NSError(domain: "com.intelryzen.rsd", code: -1)
        }
        let strData = subdata(in: cursor..<nullIdx)
        cursor = nullIdx + 1
        guard let str = String(data: strData, encoding: .utf8) else {
            throw NSError(domain: "com.intelryzen.rsd", code: -2)
        }
        return str
    }
}