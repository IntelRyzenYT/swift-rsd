import RSDCDTunnel
import RSDShared
import Sock
import Foundation

extension DeviceConnection {
    func connectToRSD() async throws -> TCPSocket? {
        guard let encryptionKey else { throw RSDError.invalidState("encryptionKey was nil")}
        
        let listenerRequest = try CreateListenerRequest.createJSON(key: encryptionKey.withUnsafeBytes({ Data($0) }) )
        let receivedResponse = try await sendEncryptedRequest(listenerRequest)
        let responseData = Data(receivedResponse.utf8)
        let port = try JSONDecoder().decode(CreateListenerResponse.self, from: responseData).createListener.port
        
        let cdtunnel = CDTunnelTransport(psk: encryptionKey, listenerIP: RSDConstants.localDevVPNHost, listenerPort: port)
        try await cdtunnel.start()
        let info = try await cdtunnel.establishTunnel(mtu: RSDConstants.defaultMTU)
        
        let localPort = UInt16.random(in: 49152...65535)
        let remotePort = info.serverRSDPort
        
        guard
            let localIP = IPv6Address(string: info.clientAddress),
            let remoteIP = IPv6Address(string: info.serverAddress)
        else {
            return nil
        }
        
        let stack = SockStack(adapter: cdtunnel)
        await stack.start()
        return try await stack.connect(
            localIP: localIP,
            localPort: localPort,
            remoteIP: remoteIP,
            remotePort: remotePort
        )
    }
}
