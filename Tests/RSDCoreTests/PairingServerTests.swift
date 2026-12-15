// Copyright (c) 2026 IntelRyzen
// SPDX-License-Identifier: MPL-2.0

import Testing
import Foundation
import CryptoKit
import SRPKit
import TLV
@_spi(Package) import RSDShared
@testable import RSDCore

final class PipeStream: ByteStream, @unchecked Sendable {
    private let lock = NSLock()
    private var pending = Data()
    private var closed = false
    weak var peer: PipeStream?

    static func pair() -> (PipeStream, PipeStream) {
        let a = PipeStream(), b = PipeStream()
        a.peer = b
        b.peer = a
        return (a, b)
    }

    func read(maxLength: Int) async throws -> Data? {
        while true {
            let chunk: Data? = lock.withLock {
                if !pending.isEmpty {
                    let chunk = pending.prefix(maxLength)
                    pending.removeFirst(chunk.count)
                    return Data(chunk)
                }
                return closed ? Data() : nil
            }
            if let chunk {
                return chunk.isEmpty ? nil : chunk
            }
            try await Task.sleep(for: .milliseconds(1))
        }
    }

    func write(_ data: Data) async throws {
        peer?.receive(data)
    }

    func close() {
        lock.withLock { closed = true }
        peer?.closeFromPeer()
    }

    private func receive(_ data: Data) {
        lock.withLock { pending.append(data) }
    }

    private func closeFromPeer() {
        lock.withLock { closed = true }
    }
}

struct MockDevice {
    let stream: PacketByteStream<RPPairingPacket>
    let altIRK = SymmetricKey(size: .bits128).withUnsafeBytes { Data($0) }

    init(stream: any ByteStream) {
        self.stream = PacketByteStream(wrapping: stream)
    }

    func send(_ object: [String: Any]) async throws {
        try await stream.sendPlain(try JSONSerialization.data(withJSONObject: object))
    }

    func receive() async throws -> [String: Any] {
        let packet = try await stream.receivePacket()
        let envelope = try JSONSerialization.jsonObject(with: packet.contents) as! [String: Any]
        #expect(envelope["originatedBy"] as? String == "device")
        return try JSONSerialization.jsonObject(with: try unwrapEnvelope(packet.contents)) as! [String: Any]
    }

    func sendTLV(_ items: [TLV8Item]) async throws {
        try await send([
            "event": ["_0": ["pairingData": ["_0": [
                "data": TLV8.serialize(items: items).base64EncodedString(),
                "kind": "setupManualPairing",
                "startNewSession": false
            ]]]]
        ])
    }

    func receiveTLV() async throws -> [TLV8Item] {
        let message = try await receive()
        let event = message["event"] as! [String: Any]
        let pairingData = (event["_0"] as! [String: Any])["pairingData"] as! [String: Any]
        let data = (pairingData["_0"] as! [String: Any])["data"] as! String
        #expect((pairingData["_0"] as! [String: Any])["kind"] as? String == "setupManualPairing")
        return try TLV8.deserialize(input: Data(base64Encoded: data)!)
    }

    func handshake() async throws -> [String: Any] {
        try await send([
            "request": ["_0": ["handshake": ["_0": [
                "hostOptions": ["attemptPairVerify": false],
                "wireProtocolVersion": 26
            ]]]]
        ])
        let response = try await receive()
        let status = (response["response"] as! [String: Any])["_1"] as! [String: Any]
        return (status["handshake"] as! [String: Any])["_0"] as! [String: Any]
    }

    func pair(pin: @Sendable () async -> String) async throws -> (pairingFile: RPPairingFile, info: OPACK) {
        _ = try await handshake()
        try await sendTLV([
            .init(type: .method, value: Data([0x00])),
            .init(type: .state, value: Data([0x01]))
        ])

        let challenge = try await receiveTLV()
        #expect(value(.state, challenge) == Data([0x02]))
        #expect(value(.publicKey, challenge)?.count == 384)

        var client = try SRPClient(
            identity: "Pair-Setup",
            password: Data(await pin().utf8),
            profile: .sha512SRP3072
        )
        let proof = try client.processChallenge(
            salt: value(.salt, challenge)!,
            serverPublicValue: value(.publicKey, challenge)!
        )
        try await sendTLV([
            .init(type: .state, value: Data([0x03])),
            .init(type: .publicKey, value: client.publicA),
            .init(type: .proof, value: proof)
        ])

        let verification = try await receiveTLV()
        #expect(value(.state, verification) == Data([0x04]))
        if let error = value(.errorResponse, verification) {
            throw PairingServerError.deviceError(error.first ?? 0)
        }
        #expect(try client.verifyServerProof(value(.proof, verification)!))

        let sessionKey = SymmetricKey(data: client.sessionKey!)
        let encryptionKey = HKDF<SHA512>.deriveKey(
            inputKeyMaterial: sessionKey,
            salt: Data("Pair-Setup-Encrypt-Salt".utf8),
            info: Data("Pair-Setup-Encrypt-Info".utf8),
            outputByteCount: 32
        )
        let deviceInfo = OPACK.dictionary([
            ("altIRK", .data(altIRK)),
            ("accountID", .string("account")),
            ("model", .string("iPhone18,1")),
            ("name", .string("iPhone")),
            ("remotepairing_udid", .string("00008150-000000000000001E"))
        ])
        let sealed = try ChaChaPoly.seal(
            TLV8.serialize(items: [.init(type: .info, value: deviceInfo.encoded())]),
            using: encryptionKey,
            nonce: try ChaChaPoly.Nonce(data: RSDConstants.psMsg05Nonce)
        )
        try await sendTLV([
            .init(type: .state, value: Data([0x05])),
            .init(type: .encryptedData, value: sealed.ciphertext + sealed.tag)
        ])

        let exchange = try await receiveTLV()
        #expect(value(.state, exchange) == Data([0x06]))
        let encrypted = value(.encryptedData, exchange)!
        let plaintext = try ChaChaPoly.open(
            try ChaChaPoly.SealedBox(
                nonce: try ChaChaPoly.Nonce(data: RSDConstants.psMsg06Nonce),
                ciphertext: encrypted.dropLast(16),
                tag: encrypted.suffix(16)
            ),
            using: encryptionKey
        )
        stream.close()

        let identity = try TLV8.deserialize(input: plaintext)
        let identifier = value(.identifier, identity)!
        let publicKey = value(.publicKey, identity)!
        let accessoryX = HKDF<SHA512>.deriveKey(
            inputKeyMaterial: sessionKey,
            salt: Data("Pair-Setup-Accessory-Sign-Salt".utf8),
            info: Data("Pair-Setup-Accessory-Sign-Info".utf8),
            outputByteCount: 32
        ).withUnsafeBytes { Data($0) }
        let signingKey = try Curve25519.Signing.PublicKey(rawRepresentation: publicKey)
        #expect(signingKey.isValidSignature(value(.signature, identity)!, for: accessoryX + identifier + publicKey))

        return (
            RPPairingFile(privateKey: Data(), publicKey: publicKey, identifier: String(decoding: identifier, as: UTF8.self)),
            try OPACK.decode(value(.info, identity)!)
        )
    }

    private func value(_ type: PairingDataComponentType, _ items: [TLV8Item]) -> Data? {
        TLV8.collect(type, from: items)
    }
}

actor Box<Value: Sendable> {
    var value: Value?
    func set(_ value: Value) { self.value = value }
}

struct PairingServerTests {
    @Test func tlv8SplitsAndCollectsLongValues() throws {
        let long = Data((0..<600).map { UInt8($0 & 0xff) })
        let data = TLV8.serialize(items: [
            .init(type: .publicKey, value: long),
            .init(type: .state, value: Data([0x02]))
        ])
        #expect(data.count == 600 + 3 * 2 + 3)

        let items = try TLV8.deserialize(input: data)
        #expect(items.count == 4)
        #expect(TLV8.collect(.publicKey, from: items) == long)
        #expect(TLV8.collect(.state, from: items) == Data([0x02]))
        #expect(TLV8.collect(.proof, from: items) == nil)
    }

    @Test func opackMatchesIdevice() throws {
        let encoded = Data(hex: "e746616c7449524b80e9e82dc06a49796b566f540019b1c77b466274416464725131313a32323a33333a34343a35353a3636436d6163761122334455665b72656d6f746570616972696e675f73657269616c5f6e756d6265724c414141414141414141414141496163636f756e744944486c6f6c7373737373456d6f64656c4e636f6d70757465722d6d6f64656c446e616d6546726565656565")
        let value = OPACK.dictionary([
            ("altIRK", .data(Data(hex: "e9e82dc06a49796b566f540019b1c77b"))),
            ("btAddr", .string("11:22:33:44:55:66")),
            ("mac", .data(Data([0x11, 0x22, 0x33, 0x44, 0x55, 0x66]))),
            ("remotepairing_serial_number", .string("AAAAAAAAAAAA")),
            ("accountID", .string("lolsssss")),
            ("model", .string("computer-model")),
            ("name", .string("reeeee"))
        ])
        #expect(value.encoded() == encoded)
        #expect(try OPACK.decode(encoded) == value)
    }

    @Test func opackBackReferences() throws {
        let decoded = try OPACK.decode(Data([0xe3, 0x41, 0x61, 0x41, 0x62, 0x41, 0x63, 0xe1, 0x41, 0x64, 0xa0, 0xa3, 0x01]))
        #expect(decoded == .dictionary([
            ("a", .string("b")),
            ("c", .dictionary([("d", .string("a"))])),
            ("d", .bool(true))
        ]))
        #expect(throws: OPACKError.self) { try OPACK.decode(Data([0xd2, 0x41, 0x61, 0xa4])) }
    }

    @Test func hostIdentity() {
        let tag = SipHash.authTag(
            altIRK: Data(base64Encoded: "Mgp6ZGPzXM2ku9br46vsiw==")!,
            identifier: "2BE6E510-0325-4365-923E-B14C6F57DB3A"
        )
        #expect(tag.base64EncodedString() == "kXjlTr2l")

        let host = HostInfo(name: "PlayPair")
        #expect(host.identifier == "aa9b5873-8cf5-3eac-9ddf-d127a6554ec3")
        #expect(host.altIRK.count == 16)
        #expect(host.authTag == SipHash.authTag(altIRK: host.altIRK, identifier: host.identifier))
    }

    @Test func pairingFileRoundTrip() throws {
        let key = Curve25519.Signing.PrivateKey()
        let file = RPPairingFile(
            privateKey: key.rawRepresentation,
            publicKey: key.publicKey.rawRepresentation,
            identifier: "aa9b5873-8cf5-3eac-9ddf-d127a6554ec3",
            altIRK: Data(repeating: 7, count: 16)
        )
        let plist = try PropertyListSerialization.propertyList(from: try file.propertyListData(), format: nil) as! [String: Any]
        #expect(Set(plist.keys) == ["private_key", "public_key", "identifier", "alt_irk"])

        let decoded = try PropertyListDecoder().decode(RPPairingFile.self, from: try file.propertyListData())
        #expect(decoded.altIRK == file.altIRK)
        #expect(decoded.privateKey == file.privateKey)
    }

    @Test func pinlessPairSetup() async throws {
        let host = HostInfo(name: "PlayPair", allowsPinlessPairing: true)
        let paired = Box<PairedDevice>()
        let server = PairingServer(hostInfo: host, pinCallback: { _ in }, pairingCallback: { await paired.set($0) })
        let (hostStream, deviceStream) = PipeStream.pair()
        let device = MockDevice(stream: deviceStream)

        async let setup: Void = server.performPairSetup(hostStream)
        let result = try await device.pair { "000000" }
        try await setup

        let pairedDevice = try #require(await paired.value)
        let file = pairedDevice.pairingFile
        #expect(pairedDevice.name == "iPhone")
        #expect(pairedDevice.udid == "00008150-000000000000001E")
        #expect(file.identifier == host.identifier)
        #expect(file.publicKey == result.pairingFile.publicKey)
        #expect(file.altIRK == device.altIRK)
        #expect(try Curve25519.Signing.PrivateKey(rawRepresentation: file.privateKey).publicKey.rawRepresentation == file.publicKey)
        #expect(result.pairingFile.identifier == host.identifier)
        #expect(result.info["altIRK"]?.data == host.altIRK)
        #expect(result.info["name"]?.string == "PlayPair")
    }

    @Test func pinPairSetup() async throws {
        let host = HostInfo(name: "PlayPair", allowsPinlessPairing: false)
        let pin = Box<Int>()
        let paired = Box<PairedDevice>()
        let server = PairingServer(hostInfo: host, pinCallback: { await pin.set($0) }, pairingCallback: { await paired.set($0) })
        let (hostStream, deviceStream) = PipeStream.pair()
        let device = MockDevice(stream: deviceStream)

        async let setup: Void = server.performPairSetup(hostStream)
        _ = try await device.pair { String(format: "%06d", await pin.value!) }
        try await setup

        #expect(await paired.value?.pairingFile.altIRK == device.altIRK)
    }

    @Test func wrongPINIsRejected() async throws {
        let host = HostInfo(name: "PlayPair", allowsPinlessPairing: false)
        let pin = Box<Int>()
        let server = PairingServer(hostInfo: host, pinCallback: { await pin.set($0) }, pairingCallback: { _ in })
        let (hostStream, deviceStream) = PipeStream.pair()
        let device = MockDevice(stream: deviceStream)

        let setup = Task { try await server.performPairSetup(hostStream) }
        await #expect(throws: PairingServerError.self) {
            _ = try await device.pair { String(format: "%06d", (await pin.value! + 1) % 1_000_000) }
        }
        await #expect(throws: PairingServerError.self) { try await setup.value }
    }
}

extension Data {
    init(hex: String) {
        var bytes: [UInt8] = []
        var index = hex.startIndex
        while index < hex.endIndex {
            let next = hex.index(index, offsetBy: 2)
            bytes.append(UInt8(hex[index..<next], radix: 16)!)
            index = next
        }
        self.init(bytes)
    }
}
