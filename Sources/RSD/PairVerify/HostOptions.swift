import CryptoKit
import Foundation

internal struct HostOptions: Sendable, Codable {
    var request = HostOptionsRequest()

    struct HostOptionsRequest: Codable, Sendable {
        var _0 = HandshakeRequest()

        struct HandshakeRequest: Codable, Sendable {
            var _0 = HandshakeDetails()

            struct HandshakeDetails: Sendable, Codable {
                var hostOptions = ["attemptPairVerify": true]
                var wireProtocolVersion = Constants.wireProtocolVersion
            }
        }
    }
}
