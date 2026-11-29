import Foundation

@inline(__always)
func binaryString(_ string: String) -> Data {
    return Data(string.utf8)
}

package final class RSDConstants: @unchecked Sendable {
    package static let rppairingMagic = binaryString("RPPairing")
    package static let cdTunnelMagic = binaryString("CDTunnel")
    
    package static let xpcMessageMagic: UInt32 = 0x29B00B92
    package static let xpcObjectMagic: UInt32 = 0x42133742
    package static let xpcProtocolVersion: UInt32 = 0x00000005

    package static let serverKeySharedInfo = binaryString("ServerEncrypt-main")
    package static let clientKeySharedInfo = binaryString("ClientEncrypt-main")

    package static let wireProtocolVersion = 19
    package static let defaultMTU: UInt16 = 16000
    package static let tlsVersion = Data([0x02, 0x03])
    package static let localDevVPNHost = "10.7.0.1"
    package static let defaultRemotePairingPort: UInt16 = 56398

    package static let http2Preface = "PRI * HTTP/2.0\r\n\r\nSM\r\n\r\n"

    package static let pvMsg02Nonce = binaryString("\0\0\0\0PV-Msg02")
    package static let pvMsg03Nonce = binaryString("\0\0\0\0PV-Msg03")
    package static let psMsg05Nonce = binaryString("\0\0\0\0PS-Msg05")
    package static let psMsg06Nonce = binaryString("\0\0\0\0PS-Msg06")

    package static let rppairingPacketHeaderMaxLength = rppairingMagic.count + 2

    package struct ServiceTypes {
        package static let remotePairingServiceType = "_remotepairing._tcp."
    }
}
