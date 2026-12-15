// Copyright (c) 2026 IntelRyzen
// SPDX-License-Identifier: MPL-2.0

import Foundation
import Sock
@_spi(Package) import RSDShared

actor TCPSocketByteStream: ByteStream {
    private let socket: TCPSocket
    private var bufferedData = Data()

    init(socket: TCPSocket) {
        self.socket = socket
    }

    func read(maxLength: Int) async throws -> Data? {
        guard maxLength > 0 else { return Data() }

        if bufferedData.isEmpty {
            guard let data = await socket.read() else { return nil }
            bufferedData = data
        }

        let length = min(maxLength, bufferedData.count)
        let data = Data(bufferedData.prefix(length))
        bufferedData.removeFirst(length)
        return data
    }

    func write(_ data: Data) async throws {
        try await socket.write(data)
    }

    nonisolated func close() {
        Task {
            await socket.close()
        }
    }
}
