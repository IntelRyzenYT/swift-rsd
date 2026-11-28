import Foundation
import Network
import CryptoKit
import Security
import Mutex
import Sock
import RSDShared

package struct CDTunnelInfo: Sendable {
    package let clientAddress: String
    package let serverAddress: String
    package let mtu: UInt16
    package let serverRSDPort: UInt16
}

private enum CDTunnelError: Error {
    case invalidMagic
    case invalidResponse
    case invalidMTU
    case connectionClosed
    case invalidIPv6Packet
    case tunnelNotEstablished
}

private struct CDTunnelHandshakeResponse: Decodable {
    struct ClientParameters: Decodable {
        let address: String
        let mtu: UInt16
    }

    let clientParameters: ClientParameters
    let serverAddress: String
    let serverRSDPort: UInt16
}

package actor CDTunnelTransport: RawIPTransport {
    private let connection: NWConnection
    private let queue = DispatchQueue(
        label: "com.intelryzen.rsd.cdtunnel.transport"
    )

    public let incomingPackets: AsyncThrowingStream<Data, any Error>
    private let packetContinuation: AsyncThrowingStream<Data, any Error>.Continuation

    private var isStarted = false
    private var isTunnelEstablished = false
    private var isFinished = false

    private var packetBuffer = Data()

    package init(
        psk: SymmetricKey,
        identity: Data = Data(),
        listenerIP: String,
        listenerPort: UInt16
    ) {
        let parameters = makeTLSParameters(
            psk: psk,
            identity: identity
        )

        self.connection = NWConnection(
            host: NWEndpoint.Host(listenerIP),
            port: NWEndpoint.Port(rawValue: listenerPort)!,
            using: parameters
        )

        var continuation: AsyncThrowingStream<Data, any Error>.Continuation!

        self.incomingPackets = AsyncThrowingStream { cont in
            continuation = cont
        }

        self.packetContinuation = continuation
    }

    package func start() async throws {
        guard !isStarted else { return }
        isStarted = true

        try await withCheckedThrowingContinuation {
            (cont: CheckedContinuation<Void, Error>) in

            let resumed = Mutex(false)

            connection.stateUpdateHandler = { [weak self] state in
                switch state {
                case .ready:
                    let shouldResume = resumed.withLock { state -> Bool in
                        guard !state else { return false }
                        state = true
                        return true
                    }

                    if shouldResume {
                        cont.resume()
                    }

                case .failed(let error):
                    let shouldResume = resumed.withLock { state -> Bool in
                        guard !state else { return false }
                        state = true
                        return true
                    }

                    if shouldResume {
                        cont.resume(throwing: error)
                    }

                    Task {
                        await self?.finishStream(with: error)
                    }

                case .cancelled:
                    let shouldResume = resumed.withLock { state -> Bool in
                        guard !state else { return false }
                        state = true
                        return true
                    }

                    if shouldResume {
                        cont.resume(throwing: CancellationError())
                    }

                    Task {
                        await self?.finishStream(with: nil)
                    }

                default:
                    break
                }
            }

            connection.start(queue: queue)
        }
    }

    package func stop() {
        connection.cancel()
        finishStream(with: nil)
    }

    package func establishTunnel(mtu: UInt16) async throws -> CDTunnelInfo {
        guard isStarted else {
            throw CDTunnelError.tunnelNotEstablished
        }

        guard !isTunnelEstablished else {
            throw CDTunnelError.tunnelNotEstablished
        }
        
        let request: [String: Any] = [
            "type": "clientHandshakeRequest",
            "mtu": mtu
        ]

        let body = try JSONSerialization.data(
            withJSONObject: request
        )
        
        let length = UInt16(body.count)

        let packet = CDTunnelPacket(length: length, content: body).serialize()

        try await sendRaw(packet)
        
        let responsePacket = try await cdTunnelPacket()

        let response = try JSONDecoder().decode(
            CDTunnelHandshakeResponse.self,
            from: responsePacket.content
        )

        let info = CDTunnelInfo(
            clientAddress: response.clientParameters.address,
            serverAddress: response.serverAddress,
            mtu: response.clientParameters.mtu,
            serverRSDPort: response.serverRSDPort
        )
        
        isTunnelEstablished = true
        startReceiveLoop()

        return info
    }

    public func sendPacket(_ packet: Data) async throws {
        guard isTunnelEstablished else {
            throw CDTunnelError.tunnelNotEstablished
        }

        try await sendRaw(packet)
    }
    
    private func cdTunnelPacket() async throws -> CDTunnelPacket {
        let headerLength = RSDConstants.cdTunnelMagic.count + 2
        let header = try await receiveExactly(headerLength)

        let length = try CDTunnelPacket.lengthFromHeader(
            header: header
        )

        let body = try await receiveExactly(Int(length))

        return try CDTunnelPacket(from: header + body)
    }

    private func sendRaw(_ data: Data) async throws {
        try await withCheckedThrowingContinuation {
            (cont: CheckedContinuation<Void, Error>) in

            connection.send(
                content: data,
                completion: .contentProcessed { error in
                    if let error {
                        cont.resume(throwing: error)
                    } else {
                        cont.resume()
                    }
                }
            )
        }
    }

    private func receiveExactly(_ count: Int) async throws -> Data {
        var result = Data()

        while result.count < count {
            let remaining = count - result.count

            let (chunk, isComplete): (Data, Bool) =
                try await withCheckedThrowingContinuation {
                    (cont: CheckedContinuation<(Data, Bool), Error>) in

                    connection.receive(
                        minimumIncompleteLength: 1,
                        maximumLength: remaining
                    ) { content, _, isComplete, error in

                        if let error {
                            cont.resume(throwing: error)
                            return
                        }

                        cont.resume(
                            returning: (content ?? Data(), isComplete)
                        )
                    }
                }

            result.append(chunk)

            if isComplete && result.count < count {
                throw CDTunnelError.connectionClosed
            }

            if chunk.isEmpty && !isComplete {
                continue
            }
        }

        return result
    }

    private func startReceiveLoop() {
        receiveNextChunk()
    }

    private func receiveNextChunk() {
        connection.receive(
            minimumIncompleteLength: 1,
            maximumLength: 65535
        ) { [weak self] content, _, isComplete, error in

            guard let self else { return }

            Task {
                if let content, !content.isEmpty {
                    await self.processIncomingBytes(content)
                }

                if let error {
                    await self.finishStream(with: error)
                } else if isComplete {
                    await self.finishStream(with: nil)
                } else {
                    await self.receiveNextChunk()
                }
            }
        }
    }
    
    private func processIncomingBytes(_ data: Data) {
        packetBuffer.append(data)

        while packetBuffer.count >= 40 {
            let start = packetBuffer.startIndex
            
            let version = packetBuffer[start] >> 4

            guard version == 6 /* ipv6 only */ else {
                finishStream(with: CDTunnelError.invalidIPv6Packet)
                return
            }

            // payload length is bytes 4, 5
            let payloadLength =
                (Int(packetBuffer[start + 4]) << 8) |
                Int(packetBuffer[start + 5])

            let totalLength = 40 + payloadLength

            // wait until get complete packet
            guard packetBuffer.count >= totalLength else {
                return
            }

            let packet = Data(packetBuffer.prefix(totalLength))
            packetBuffer.removeFirst(totalLength)

            packetContinuation.yield(packet)
        }
    }

    private func finishStream(with error: Error?) {
        guard !isFinished else { return }
        isFinished = true

        if let error {
            packetContinuation.finish(throwing: error)
        } else {
            packetContinuation.finish()
        }
    }
}
