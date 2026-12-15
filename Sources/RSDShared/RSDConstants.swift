// Copyright (c) 2026 IntelRyzen
// SPDX-License-Identifier: MPL-2.0

import Foundation

@inline(__always)
func binaryString(_ string: String) -> Data {
    return Data(string.utf8)
}

@_spi(Package) public final class RSDConstants: @unchecked Sendable {
    @_spi(Package) public static let rppairingMagic = binaryString("RPPairing")
    @_spi(Package) public static let cdTunnelMagic = binaryString("CDTunnel")
    
    @_spi(Package) public static let xpcMessageMagic: UInt32 = 0x29B00B92
    @_spi(Package) public static let xpcObjectMagic: UInt32 = 0x42133742
    @_spi(Package) public static let xpcProtocolVersion: UInt32 = 0x00000005

    @_spi(Package) public static let serverKeySharedInfo = binaryString("ServerEncrypt-main")
    @_spi(Package) public static let clientKeySharedInfo = binaryString("ClientEncrypt-main")

    @_spi(Package) public static let wireProtocolVersion = 19
    @_spi(Package) public static let defaultMTU: UInt16 = 16000
    @_spi(Package) public static let tlsVersion = Data([0x02, 0x03])
    @_spi(Package) public static let localDevVPNHost = "10.7.0.1"
    @_spi(Package) public static let defaultRemotePairingPort: UInt16 = 56398

    @_spi(Package) public static let http2Preface = "PRI * HTTP/2.0\r\n\r\nSM\r\n\r\n"

    @_spi(Package) public static let pvMsg02Nonce = binaryString("\0\0\0\0PV-Msg02")
    @_spi(Package) public static let pvMsg03Nonce = binaryString("\0\0\0\0PV-Msg03")
    @_spi(Package) public static let psMsg05Nonce = binaryString("\0\0\0\0PS-Msg05")
    @_spi(Package) public static let psMsg06Nonce = binaryString("\0\0\0\0PS-Msg06")

    @_spi(Package) public static let rppairingPacketHeaderMaxLength = rppairingMagic.count + 2

    @_spi(Package) public struct ServiceTypes {
        @_spi(Package) public static let remotePairingServiceType = "_remotepairing._tcp."
        @_spi(Package) public static let pairableHostServiceType = "_remotepairing-pairable-host._tcp"
    }
}
