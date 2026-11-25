import Foundation

@inline(__always)
func binaryString(_ string: String) -> Data {
    return Data(string.utf8)
}

internal final class Constants: @unchecked Sendable {
    static let rppairingMagic = binaryString("RPPairing")
    static let cdTunnelMagic = binaryString("CDTunnel")
    static let xpcMessageMagic = 0x29B0_0B92
    static let xpcObjectMagic = 0x4213_3742

    static let serverKeySharedInfo = binaryString("ServerEncrypt-main")
    static let clientKeySharedInfo = binaryString("ClientEncrypt-main")

    static let wireProtocolVersion = 19
    static let defaultMTU = 16000
    static let tlsVersion = Data([0x02, 0x03])
    static let localDevVPNHost = "10.7.0.1"
    static let defaultRemotePairingPort: UInt16 = 49152

    static let http2Preface = "PRI * HTTP/2.0\r\n\r\nSM\r\n\r\n"

    static let pvMsg02Nonce = binaryString("\0\0\0\0PV-Msg02")
    static let pvMsg03Nonce = binaryString("\0\0\0\0PV-Msg03")
    static let psMsg05Nonce = binaryString("\0\0\0\0PS-Msg05")
    static let psMsg06Nonce = binaryString("\0\0\0\0PS-Msg06")

    static let rppairingPacketHeaderMaxLength = rppairingMagic.count + 2

    struct ServiceTypes {
        static let remotePairingServiceType = "_remotepairing._tcp."
    }
}
