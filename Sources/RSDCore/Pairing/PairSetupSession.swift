// Copyright (c) 2026 IntelRyzen
// SPDX-License-Identifier: MPL-2.0

import Foundation
import TLV
import CryptoKit
import SRPKit
@_spi(Package) import RSDShared

public struct PairedDevice: Sendable {
    public let name: String
    public let model: String
    public let udid: String
    public let pairingFile: RPPairingFile
}

struct PairSetupSession {
    private static let username = "Pair-Setup"
    private static let modulusLength = 384

    private let hostInfo: HostInfo
    private let pairingFile: RPPairingFile
    private let signingKey: Curve25519.Signing.PrivateKey
    private let salt: Data
    private var srp: SRPServer
    private var sessionKey: SymmetricKey?

    init(hostInfo: HostInfo, pin: String) throws {
        let signingKey = Curve25519.Signing.PrivateKey()
        let salt = try SRPRegistration.generateSalt()
        let verifier = try SRPRegistration.makeVerifier(
            identity: Self.username,
            password: Data(pin.utf8),
            salt: salt,
            profile: .sha512SRP3072
        )

        var srp: SRPServer
        repeat {
            srp = try SRPServer(
                identity: Self.username,
                salt: salt,
                verifier: verifier,
                profile: .sha512SRP3072
            )
        } while srp.publicB.count != Self.modulusLength

        self.hostInfo = hostInfo
        self.signingKey = signingKey
        self.salt = salt
        self.srp = srp
        self.pairingFile = RPPairingFile(
            privateKey: signingKey.rawRepresentation,
            publicKey: signingKey.publicKey.rawRepresentation,
            identifier: hostInfo.identifier
        )
    }

    func challengeTLV8Payload() -> [TLV8Item] {
        return [
            .init(type: .state, value: Data([0x02])),
            .init(type: .salt, value: salt),
            .init(type: .publicKey, value: srp.publicB)
        ]
    }

    mutating func proofTLV8Payload(devicePublicKey: Data, deviceProof: Data) throws -> [TLV8Item] {
        let serverProof: Data
        do {
            serverProof = try srp.verifyClientProof(clientPublicValue: devicePublicKey, proof: deviceProof)
        } catch SRPError.invalidClientProof {
            throw PairingServerError.wrongPIN
        }

        guard let key = srp.sessionKey else {
            throw PairingServerError.invalidPairSetup
        }
        sessionKey = SymmetricKey(data: key)

        return [
            .init(type: .state, value: Data([0x04])),
            .init(type: .proof, value: serverProof)
        ]
    }

    func pairedDevice(fromEncryptedData encryptedData: Data) throws -> PairedDevice {
        guard encryptedData.count > 16 else {
            throw PairingServerError.invalidPairSetup
        }

        let sealedBox = try ChaChaPoly.SealedBox(
            nonce: try ChaChaPoly.Nonce(data: RSDConstants.psMsg05Nonce),
            ciphertext: encryptedData.dropLast(16),
            tag: encryptedData.suffix(16)
        )
        let plaintext = try ChaChaPoly.open(sealedBox, using: try encryptionKey())

        guard let infoData = TLV8.collect(.info, from: try TLV8.deserialize(input: plaintext)) else {
            throw PairingServerError.missingDeviceInfo("info")
        }
        let info = try OPACK.decode(infoData)

        guard let altIRK = info["altIRK"]?.data, altIRK.count == 16 else {
            throw PairingServerError.missingDeviceInfo("altIRK")
        }

        func field(_ key: String) throws -> String {
            guard let value = info[key]?.string else {
                throw PairingServerError.missingDeviceInfo(key)
            }
            return value
        }

        var pairingFile = self.pairingFile
        pairingFile.altIRK = altIRK

        return PairedDevice(
            name: try field("name"),
            model: try field("model"),
            udid: try field("remotepairing_udid"),
            pairingFile: pairingFile
        )
    }

    func identityTLV8Payload() throws -> [TLV8Item] {
        guard let sessionKey else {
            throw PairingServerError.invalidPairSetup
        }

        let accessoryX = HKDF<SHA512>.deriveKey(
            inputKeyMaterial: sessionKey,
            salt: Data("Pair-Setup-Accessory-Sign-Salt".utf8),
            info: Data("Pair-Setup-Accessory-Sign-Info".utf8),
            outputByteCount: 32
        ).withUnsafeBytes { Data($0) }

        let identifier = Data(pairingFile.identifier.utf8)
        let signature = try signingKey.signature(for: accessoryX + identifier + pairingFile.publicKey)

        let info = OPACK.dictionary([
            ("altIRK", .data(hostInfo.altIRK)),
            ("btAddr", .string("11:22:33:44:55:66")),
            ("mac", .data(Data([0x11, 0x22, 0x33, 0x44, 0x55, 0x66]))),
            ("remotepairing_serial_number", .string("AAAAAAAAAAAA")),
            ("accountID", .string(pairingFile.identifier)),
            ("remotepairing_udid", .string("")),
            ("model", .string(hostInfo.model)),
            ("name", .string(hostInfo.name))
        ])

        let innerTLV8 = TLV8.serialize(items: [
            .init(type: .identifier, value: identifier),
            .init(type: .publicKey, value: pairingFile.publicKey),
            .init(type: .signature, value: signature),
            .init(type: .info, value: info.encoded())
        ])

        let sealedBox = try ChaChaPoly.seal(
            innerTLV8,
            using: try encryptionKey(),
            nonce: try ChaChaPoly.Nonce(data: RSDConstants.psMsg06Nonce)
        )

        return [
            .init(type: .encryptedData, value: sealedBox.ciphertext + sealedBox.tag),
            .init(type: .state, value: Data([0x06]))
        ]
    }

    private func encryptionKey() throws -> SymmetricKey {
        guard let sessionKey else {
            throw PairingServerError.invalidPairSetup
        }

        return HKDF<SHA512>.deriveKey(
            inputKeyMaterial: sessionKey,
            salt: Data("Pair-Setup-Encrypt-Salt".utf8),
            info: Data("Pair-Setup-Encrypt-Info".utf8),
            outputByteCount: 32
        )
    }
}
