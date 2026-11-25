import CryptoKit
import Foundation

func buildHostOptionsRequest() throws -> Data {
    return try JSONSerialization.data(withJSONObject: [
        "request": [
            "_0": [
                "handshake": [
                    "_0": [
                        "hostOptions": [
                            "attemptPairVerify": true
                        ],
                        "wireProtocolVersion": Constants.wireProtocolVersion
                    ]
                ]
            ]
        ]
    ])
}