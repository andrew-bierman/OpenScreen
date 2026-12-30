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
        XCTAssertNil(PairingSecret.decode(""))
        XCTAssertNil(PairingSecret.decode("+1" + String(repeating: "0", count: 30)))

        // Uppercase hex and surrounding whitespace decode identically to lowercase.
        let upper = "  \n" + first.code.uppercased() + "\t "
        XCTAssertEqual(PairingSecret.decode(upper), first.bytes)
        let known = "0123456789abcdefFEDCBA9876543210"
        XCTAssertEqual(
            PairingSecret.decode(known),
            Data([0x01, 0x23, 0x45, 0x67, 0x89, 0xab, 0xcd, 0xef, 0xfe, 0xdc, 0xba, 0x98, 0x76, 0x54, 0x32, 0x10])
        )
    }

    func testPairingWireValidationBoundaries() {
        let requestID = UUID()
        let validFingerprint = String(repeating: "a9", count: 32)
        XCTAssertTrue(PairingHello(requestID: requestID, displayName: "Living Room iPhone", requiresApproval: true).isValid)
        XCTAssertFalse(PairingHello(requestID: requestID, displayName: "   \n\t ", requiresApproval: true).isValid)
        XCTAssertFalse(PairingHello(requestID: requestID, displayName: "Bad\u{0007}Name", requiresApproval: true).isValid)
        XCTAssertFalse(PairingHello(requestID: requestID, displayName: String(repeating: "a", count: 65), requiresApproval: true).isValid)

        XCTAssertTrue(PairingResponse(requestID: requestID, decision: .accepted, receiverFingerprint: validFingerprint, name: "Apple TV").isValid)
        XCTAssertFalse(PairingResponse(requestID: requestID, decision: .accepted, receiverFingerprint: validFingerprint.uppercased(), name: "Apple TV").isValid)
        XCTAssertFalse(PairingResponse(requestID: requestID, decision: .accepted, receiverFingerprint: String(repeating: "a", count: 63), name: "Apple TV").isValid)
        XCTAssertFalse(PairingResponse(requestID: requestID, decision: .accepted, receiverFingerprint: validFingerprint, name: "TV\u{001B}").isValid)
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
    func testSecureChannelEnablesTCPNoDelayForInteractiveControls() throws {
        let secret = try PairingSecret()
        let pskParams = SecureReceiverChannel.parameters(key: secret.bytes)
        let pskTCP = try XCTUnwrap(pskParams.defaultProtocolStack.transportProtocol as? NWProtocolTCP.Options)
        XCTAssertTrue(pskTCP.noDelay)
        XCTAssertTrue(pskParams.includePeerToPeer)

        let identity = try DeviceIdentity.load(namespace: "org.openscreen.tests.transport.nodelay")
        let approvalParams = SecureReceiverChannel.approvalParameters(identity: identity)
        let approvalTCP = try XCTUnwrap(approvalParams.defaultProtocolStack.transportProtocol as? NWProtocolTCP.Options)
        XCTAssertTrue(approvalTCP.noDelay)
        XCTAssertTrue(approvalParams.includePeerToPeer)
    }

    func testAuthenticatedLoopbackCommandBurstPreservesOrder() async throws {
        let secret = try PairingSecret()
        let listener = try NWListener(using: SecureReceiverChannel.parameters(key: secret.bytes), on: .any)
        let listening = expectation(description: "Listener ready")
        let burstDelivered = expectation(description: "All rapid seek commands delivered in order")
        let server = ReceiverTestChannelHolder()
        let burst = ReceiverBurstObservation()
        let expectedPositions = (1...20).map { Double($0) * 5.0 }

        listener.stateUpdateHandler = { state in if case .ready = state { listening.fulfill() } }
        listener.newConnectionHandler = { connection in
            Task { @MainActor in
                let channel = SecureReceiverChannel(connection: connection)
                server.channel = channel
                channel.onPacket = { packet in
                    if case .seek(let seconds) = packet.command {
                        burst.receivedPositions.append(seconds)
                        if burst.receivedPositions.count == expectedPositions.count {
                            burstDelivered.fulfill()
                            channel.cancel()
                        }
                    }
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
            if state == "Connected" {
                for position in expectedPositions {
                    client.send(ReceiverPacket(command: .seek(position)))
                }
            }
        }
        client.start()
        defer { client.cancel() }
        await fulfillment(of: [burstDelivered], timeout: 5)
        XCTAssertEqual(burst.receivedPositions, expectedPositions)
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
    /// The largest status a TV can build, in the least compact form: control characters take six bytes each in JSON.
    private func largestStatus() -> ReceiverStatus {
        let title = String(repeating: "\u{1}", count: 2_048)
        let entries = (0..<ReceiverQueueWindow.limit).map { _ in ReceiverQueueEntry(id: UUID(), title: ReceiverStatus.shortened(title)) }
        var status = ReceiverStatus(phase: "Multiview", queueCount: 100, currentTitle: title, currentID: entries[20].id)
        status.tiles = (0..<4).map { _ in ReceiverTileStatus(id: UUID(), title: title, phase: "Playing", message: nil, hasAudio: false) }
        status.queue = ReceiverQueueWindow(firstIndex: 60, items: entries)
        status.subtitles = (0..<16).map { _ in ReceiverSubtitleLabel(label: String(repeating: "\"", count: 128), language: "en") }
        status.selectedSubtitle = 3
        return status
    }

    func testStatusFromAnOlderTVHasNoQueueList() throws {
        let older = Data(#"{"phase":"Playing","position":3,"queueCount":2}"#.utf8)
        let status = try JSONDecoder().decode(ReceiverStatus.self, from: older)
        XCTAssertEqual(status.queueCount, 2)
        XCTAssertNil(status.queue, "Without a list the phone must not send item commands")
        XCTAssertNil(status.subtitles)
    }

    func testOversizedStatusShrinksAroundTheCurrentVideo() throws {
        var status = largestStatus()
        let whole = status
        XCTAssertTrue(status.shrink())
        XCTAssertEqual(status.currentTitle?.count, 80)
        XCTAssertEqual(status.queue, whole.queue, "Long titles are cut before any queue item goes")
        while (status.queue?.items.count ?? 0) > 1 { XCTAssertTrue(status.shrink()) }
        XCTAssertEqual(status.queue?.items.first?.id, whole.currentID)
        XCTAssertEqual(status.queue?.firstIndex, 80)
        XCTAssertNotNil(status.subtitles)
        XCTAssertTrue(status.shrink())
        XCTAssertEqual(status.queue?.items, [], "An empty list still tells the phone it can use item commands")
        XCTAssertTrue(status.shrink())
        XCTAssertNil(status.subtitles)
        XCTAssertFalse(status.shrink())

        // One visible character can hold many bytes.
        let stacked = String(repeating: "e" + String(repeating: "\u{301}", count: 500), count: 2)
        XCTAssertLessThanOrEqual(ReceiverStatus.shortened(stacked).utf8.count, 320)
        XCTAssertEqual(ReceiverStatus.shortened("Short"), "Short")
    }

    func testLargestStatusCrossesTheRealChannelAndKeepsItOpen() async throws {
        let secret = try PairingSecret()
        let listener = try NWListener(using: SecureReceiverChannel.parameters(key: secret.bytes), on: .any)
        let listening = expectation(description: "Listener ready")
        let largest = expectation(description: "Largest status arrived")
        let after = expectation(description: "The channel still works afterwards")
        let server = ReceiverTestChannelHolder()
        let status = largestStatus()
        listener.stateUpdateHandler = { state in if case .ready = state { listening.fulfill() } }
        listener.newConnectionHandler = { connection in
            Task { @MainActor in
                let channel = SecureReceiverChannel(connection: connection)
                server.channel = channel
                channel.onState = { state in
                    guard state == "Connected" else { return }
                    channel.send(ReceiverPacket(status: status))
                    channel.send(ReceiverPacket(status: ReceiverStatus(phase: "Playing")))
                }
                channel.start()
            }
        }
        listener.start(queue: .main)
        defer { listener.cancel(); server.channel?.cancel() }
        await fulfillment(of: [listening], timeout: 3)
        let port = try XCTUnwrap(listener.port)
        let client = SecureReceiverChannel(connection: NWConnection(host: "127.0.0.1", port: port, using: SecureReceiverChannel.parameters(key: secret.bytes)))
        client.onPacket = { packet in
            if packet.status?.phase == "Multiview" {
                XCTAssertEqual(packet.status?.queueCount, 100)
                XCTAssertNotNil(packet.status?.queue)
                largest.fulfill()
            } else { after.fulfill() }
        }
        client.start()
        defer { client.cancel() }
        await fulfillment(of: [largest, after], timeout: 5, enforceOrder: true)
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

@MainActor
private final class ReceiverBurstObservation {
    var receivedPositions: [Double] = []
}
