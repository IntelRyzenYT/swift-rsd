import Foundation
import CryptoKit
@_spi(Package) import RSDShared
import Network
import TLV
import Mutex

public enum PairingServerError: LocalizedError {
    case invalidPairSetup
    
    public var errorDescription: String? {
        switch self {
        case .invalidPairSetup:
            "The device sent an invalid Pair-Setup handshake."
        }
    }
}

public actor PairingServer {
    private var listener: PairingServerListener?
    private let hostInfo: HostInfo
    private let pinCallback: @Sendable (Int) async -> ()
    
    public init(hostInfo: HostInfo, pinCallback: @Sendable @escaping (Int) async -> ()) {
        self.hostInfo = hostInfo
        self.pinCallback = pinCallback
    }
    
    public func start() async throws {
        if listener == nil {
            listener = PairingServerListener(hostInfo: hostInfo) { [weak self] stream in
                try await self?.performPairSetup(stream)
            }
        }
        try await listener?.start()
    }
    
    private func performPairSetup(_ stream: any ByteStream) async throws {
        let packetStream = PacketByteStream<RPPairingPacket>(wrapping: stream)
        
        try await handshake(on: packetStream)
        
    }
    
    private func handshake(on stream: PacketByteStream<RPPairingPacket>) async throws {
        let envelope = try await stream.receivePacket().contents
        let handshake = try JSONDecoder().decode(RPPairingMessage.self, from: try unwrapEnvelope(envelope))
        
        guard
            case let .request(request) = handshake,
            case let .handshake(handshakeRequest) = request,
            !handshakeRequest.hostOptions.attemptPairVerify
        else {
            throw PairingServerError.invalidPairSetup
        }
        
        let message = try RPPairingMessage.createHandshakeResponse(
            allowsPinlessPairing: hostInfo.allowsPinlessPairing,
            peerInfo: .init(name: hostInfo.name, model: hostInfo.model)
        )
        try await stream.sendPlain(message)
    }
    
}
