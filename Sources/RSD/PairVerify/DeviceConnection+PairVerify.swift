import CryptoKit
import Foundation

extension DeviceConnection {
    public func performPairVerify() async throws {
        let hostOptionsRequest = try JSONEncoder().encode(HostOptions())

        let xPrivateKey = Curve25519.KeyAgreement.PrivateKey()
        let xPublicKey = xPrivateKey.publicKey

        try await send(Data([]))  // TODO: Figure out how to get this TLV8 stuff bruhhhh

    }
}
