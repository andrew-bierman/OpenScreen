import XCTest
import Network
import CastCore
@testable import OpenScreen

@MainActor
final class ReceiverTransportTests: XCTestCase {
    func testRandomPairingCodeAndExpiry() throws {
        let now = Date(timeIntervalSince1970: 100)
        let first = try PairingSecret(now: now)
        let second = try PairingSecret(now: now)
        XCTAssertEqual(first.code.count, 32)
        XCTAssertEqual(PairingSecret.decode(first.code), first.bytes)
        XCTAssertNotEqual(first.bytes, second.bytes)
        XCTAssertTrue(first.isValid(at: now.addingTimeInterval(599)))
        XCTAssertFalse(first.isValid(at: now.addingTimeInterval(600)))
        XCTAssertNil(PairingSecret.decode("1234"))
        XCTAssertNil(PairingSecret.decode(String(repeating: "g", count: 32)))
    }
    func testQueueCommandRoundTrip() throws {
        let url = try XCTUnwrap(URL(string: "https://example.org/authorized.mp4"))
        let commands: [ReceiverCommand] = [.enqueue(url, title: "Fixture"), .next, .retryCurrent, .removeCurrent]
        for command in commands {
            let data = try ReceiverWire.encode(ReceiverPacket(command: command))
            XCTAssertEqual(try JSONDecoder().decode(ReceiverPacket.self, from: data.dropFirst(4)).command, command)
        }
    }
    func testFramingRejectsEmptyOversizedAndTruncatedHeaders() throws {
        XCTAssertNil(ReceiverWire.length(Data([0, 0, 0, 0])))
        XCTAssertNil(ReceiverWire.length(Data([0, 0, 64, 1])))
        XCTAssertNil(ReceiverWire.length(Data([0, 1])))
        let encoded = try ReceiverWire.encode(ReceiverPacket(command: .seek(42)))
        XCTAssertEqual(ReceiverWire.length(Data(encoded.prefix(4))), encoded.count - 4)
        let packet = try JSONDecoder().decode(ReceiverPacket.self, from: encoded.dropFirst(4))
        XCTAssertEqual(packet.command, .seek(42))
        XCTAssertThrowsError(try ReceiverWire.encode(ReceiverPacket(status: ReceiverStatus(phase: String(repeating: "x", count: 20_000)))))
    }
    func testAuthenticatedLoopbackCommandAndRevocation() async throws {
        let secret = try PairingSecret()
        let listener = try NWListener(using: SecureReceiverChannel.parameters(key: secret.bytes), on: .any)
        let listening = expectation(description: "Listener ready")
        let delivered = expectation(description: "Authenticated command delivered")
        let revoked = expectation(description: "Connection cancelled")
        let server = ReceiverTestChannelHolder()
        listener.stateUpdateHandler = { state in if case .ready = state { listening.fulfill() } }
        listener.newConnectionHandler = { connection in
            Task { @MainActor in
                let channel = SecureReceiverChannel(connection: connection)
                server.channel = channel
                channel.onPacket = { packet in
                    XCTAssertEqual(packet.command, .pause)
                    delivered.fulfill()
                    channel.cancel()
                }
                channel.start()
            }
        }
        listener.start(queue: .main)
        defer { listener.cancel(); server.channel?.cancel() }
        await fulfillment(of: [listening], timeout: 3)
        let port = try XCTUnwrap(listener.port)
        let client = SecureReceiverChannel(connection: NWConnection(host: "127.0.0.1", port: port, using: SecureReceiverChannel.parameters(key: secret.bytes)))
        client.onState = { state in
            if state == "Connected" { client.send(ReceiverPacket(command: .pause)) }
            if state.hasPrefix("Disconnected") { revoked.fulfill() }
        }
        client.start()
        defer { client.cancel() }
        await fulfillment(of: [delivered, revoked], timeout: 5)
    }
    func testWrongSecretCannotDeliverCommand() async throws {
        let secret = try PairingSecret()
        let wrong = try PairingSecret()
        let listener = try NWListener(using: SecureReceiverChannel.parameters(key: secret.bytes), on: .any)
        let listening = expectation(description: "Listener ready")
        let delivered = expectation(description: "Wrong secret must not deliver command")
        delivered.isInverted = true
        let server = ReceiverTestChannelHolder()
        listener.stateUpdateHandler = { state in if case .ready = state { listening.fulfill() } }
        listener.newConnectionHandler = { connection in
            Task { @MainActor in
                let channel = SecureReceiverChannel(connection: connection)
                server.channel = channel; channel.onPacket = { _ in delivered.fulfill() }; channel.start()
            }
        }
        listener.start(queue: .main)
        defer { listener.cancel(); server.channel?.cancel() }
        await fulfillment(of: [listening], timeout: 3)
        let port = try XCTUnwrap(listener.port)
        let client = SecureReceiverChannel(connection: NWConnection(host: "127.0.0.1", port: port, using: SecureReceiverChannel.parameters(key: wrong.bytes)))
        client.onState = { state in if state == "Connected" { client.send(ReceiverPacket(command: .play)) } }
        client.start()
        defer { client.cancel() }
        await fulfillment(of: [delivered], timeout: 2)
    }

    func testAuthenticatedChannelRejectsOversizedFrame() async throws {
        try await assertAuthenticatedRejection(Data([0, 0, 64, 1]))
    }

    func testAuthenticatedChannelRejectsInvalidJSON() async throws {
        try await assertAuthenticatedRejection(Data([0, 0, 0, 1, 0xff]))
    }

    func testAuthenticatedChannelRejectsInvalidCommand() async throws {
        try await assertAuthenticatedRejection(ReceiverWire.encode(ReceiverPacket(command: .seek(-1))))
    }

    func testAuthenticatedChannelRejectsTruncatedHeader() async throws {
        try await assertAuthenticatedRejection(Data([0, 0]), finishSending: true)
    }

    func testAuthenticatedChannelRejectsTruncatedBody() async throws {
        try await assertAuthenticatedRejection(Data([0, 0, 0, 8, 0x7b]), finishSending: true)
    }

    private func assertAuthenticatedRejection(_ bytes: Data, finishSending: Bool = false) async throws {
        let secret = try PairingSecret()
        let listener = try NWListener(using: SecureReceiverChannel.parameters(key: secret.bytes), on: .any)
        let listening = expectation(description: "Listener ready")
        let authenticated = expectation(description: "TLS authenticated before malformed frame")
        let rejected = expectation(description: "Receiver cancelled malformed authenticated connection")
        let server = ReceiverTestChannelHolder()
        let observation = ReceiverRejectionObservation()
        listener.stateUpdateHandler = { state in if case .ready = state { listening.fulfill() } }
        listener.newConnectionHandler = { connection in
            Task { @MainActor in
                let channel = SecureReceiverChannel(connection: connection)
                server.channel = channel
                channel.onPacket = { _ in observation.receivedPackets += 1 }
                channel.onState = { state in
                    if state == "Connected" {
                        observation.didAuthenticate = true
                        authenticated.fulfill()
                    } else if state.hasPrefix("Disconnected") {
                        rejected.fulfill()
                    }
                }
                channel.start()
            }
        }
        listener.start(queue: .main)
        defer { listener.cancel(); server.channel?.cancel() }
        await fulfillment(of: [listening], timeout: 3)
        let port = try XCTUnwrap(listener.port)
        // A raw NWConnection deliberately bypasses the outbound encoder, while still
        // negotiating the same real TLS PSK transport as production clients.
        let client = NWConnection(host: "127.0.0.1", port: port, using: SecureReceiverChannel.parameters(key: secret.bytes))
        client.stateUpdateHandler = { state in
            if case .ready = state {
                client.send(content: bytes, completion: .contentProcessed { _ in
                    // Terminate the peer only after Network has processed its partial
                    // frame, exercising the receiver's real incomplete-read path.
                    if finishSending { client.cancel() }
                })
            }
        }
        client.start(queue: .main)
        defer { client.cancel() }
        await fulfillment(of: [authenticated, rejected], timeout: 5, enforceOrder: true)
        XCTAssertTrue(observation.didAuthenticate)
        XCTAssertEqual(observation.receivedPackets, 0)
    }
}

@MainActor
private final class ReceiverRejectionObservation {
    var receivedPackets = 0
    var didAuthenticate = false
}
