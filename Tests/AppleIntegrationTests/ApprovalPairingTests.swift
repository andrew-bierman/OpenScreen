import XCTest
import Network
import Security
import CastCore
@testable import OpenScreen

@MainActor
private final class ApprovalTraffic {
    var packets: [ReceiverPacket] = []
    var connected = false
    var disconnected = false
    var decisions: [PairingDecision] { packets.compactMap { $0.approval?.decision } }
    var statuses: [ReceiverStatus] { packets.compactMap(\.status) }
}

@MainActor
private final class ApprovalFixture {
    let tv: DeviceIdentity
    let phone: DeviceIdentity
    let trust: DeviceTrustStore
    let server: ReceiverApprovalServer
    var commands: [ReceiverCommand] = []
    var channels: [SecureReceiverChannel] = []

    init(displayName: String = "Approval fixture") throws {
        tv = try DeviceIdentity.load(namespace: "org.openscreen.tests.approval.tv")
        phone = try DeviceIdentity.load(namespace: "org.openscreen.tests.approval.phone")
        trust = try DeviceTrustStore(namespace: "org.openscreen.tests.approval.memory", inMemory: true)
        server = ReceiverApprovalServer(identity: tv, trustStore: trust, displayName: displayName)
        server.statusProvider = { ReceiverStatus(phase: "Idle", queueCount: 0) }
        server.onCommand = { [weak self] command in
            self?.commands.append(command)
            return ReceiverStatus(phase: "Controlled", queueCount: 0)
        }
    }

    func connect(pin: String? = nil, identity: DeviceIdentity? = nil) throws -> (SecureReceiverChannel, ApprovalTraffic) {
        let rawPort = try XCTUnwrap(server.port)
        let port = try XCTUnwrap(NWEndpoint.Port(rawValue: rawPort))
        let channel = SecureReceiverChannel(connection: NWConnection(host: "127.0.0.1", port: port,
            using: SecureReceiverChannel.approvalParameters(identity: identity ?? phone, expectedPeerFingerprint: pin ?? tv.fingerprint)))
        let traffic = ApprovalTraffic()
        channel.onState = { state in
            if state == "Connected" { traffic.connected = true }
            if state.hasPrefix("Disconnected") { traffic.disconnected = true }
        }
        channel.onPacket = { traffic.packets.append($0) }
        channels.append(channel)
        channel.start()
        return (channel, traffic)
    }

    func stop() {
        channels.forEach { $0.cancel() }
        server.stop()
    }
}

@MainActor
final class ApprovalPairingTests: XCTestCase {
    func testFirstApprovalDoesNotDiscloseStatusAndEnablesOnlyApprovedControl() async throws {
        let fixture = try await startFixture()
        defer { fixture.stop() }
        let (channel, traffic) = try fixture.connect()
        try await waitUntil { traffic.connected }
        XCTAssertEqual(channel.peerFingerprint, fixture.tv.fingerprint)
        let hello = PairingHello(requestID: UUID(), displayName: "Test phone", requiresApproval: true)
        channel.send(ReceiverPacket(hello: hello))
        try await waitUntil { traffic.decisions == [.waiting] }
        XCTAssertTrue(traffic.statuses.isEmpty)
        XCTAssertTrue(fixture.commands.isEmpty)
        XCTAssertTrue(fixture.trust.records.isEmpty)
        fixture.server.statusProvider = { ReceiverStatus(phase: "Unauthorized broadcast") }
        fixture.server.broadcastStatus()
        fixture.server.statusProvider = { ReceiverStatus(phase: "Idle") }
        fixture.server.approvePending(requestID: try XCTUnwrap(fixture.server.pending?.id))
        try await waitUntil { traffic.decisions == [.waiting, .accepted] && !traffic.statuses.isEmpty }
        XCTAssertTrue(fixture.trust.contains(fingerprint: fixture.phone.fingerprint))
        channel.send(ReceiverPacket(command: .pause))
        try await waitUntil { fixture.commands == [.pause] && traffic.statuses.last?.phase == "Controlled" }
        XCTAssertFalse(traffic.statuses.contains { $0.phase == "Unauthorized broadcast" })
    }

    func testRememberedReconnectSkipsPromptButPhoneCanDemandFreshApproval() async throws {
        let fixture = try await startFixture()
        defer { fixture.stop() }
        try fixture.trust.remember(fingerprint: fixture.phone.fingerprint, name: "Saved phone")
        let (remembered, first) = try fixture.connect()
        try await waitUntil { first.connected }
        remembered.send(ReceiverPacket(hello: PairingHello(requestID: UUID(), displayName: "Test phone", requiresApproval: false)))
        try await waitUntil { first.decisions == [.accepted] }
        XCTAssertNil(fixture.server.pending)
        remembered.cancel()
        let (fresh, second) = try fixture.connect()
        try await waitUntil { second.connected }
        let hello = PairingHello(requestID: UUID(), displayName: "Test phone", requiresApproval: true)
        fresh.send(ReceiverPacket(hello: hello))
        try await waitUntil { second.decisions == [.waiting] }
        let approvalID = try XCTUnwrap(fixture.server.pending?.id)
        XCTAssertNotEqual(approvalID, hello.requestID)
        XCTAssertTrue(second.statuses.isEmpty)
        fixture.server.declinePending(requestID: approvalID)
        try await waitUntil { second.disconnected }
        XCTAssertFalse(second.decisions.contains(.accepted))
    }

    func testARequestThatEndsLeavesTheConnectedPhonesMessage() async throws {
        let fixture = try await startFixture()
        defer { fixture.stop() }
        try fixture.trust.remember(fingerprint: fixture.phone.fingerprint, name: "Saved phone")
        let (connected, first) = try fixture.connect()
        try await waitUntil { first.connected }
        connected.send(ReceiverPacket(hello: PairingHello(requestID: UUID(), displayName: "Test phone", requiresApproval: false)))
        try await waitUntil { first.decisions == [.accepted] }
        XCTAssertEqual(fixture.server.message, "Connected")

        let other = try DeviceIdentity.load(namespace: "org.openscreen.tests.approval.replacement-phone")
        for declines in [true, false] {
            let (channel, traffic) = try fixture.connect(identity: other)
            try await waitUntil { traffic.connected }
            channel.send(ReceiverPacket(hello: PairingHello(requestID: UUID(), displayName: "Other phone", requiresApproval: true)))
            try await waitUntil { traffic.decisions == [.waiting] }
            XCTAssertEqual(fixture.server.message, "A phone is asking to connect")
            if declines {
                fixture.server.declinePending(requestID: try XCTUnwrap(fixture.server.pending?.id))
                try await waitUntil { traffic.disconnected }
            } else {
                channel.cancel()
                try await waitUntil { fixture.server.pending == nil }
            }
            XCTAssertEqual(fixture.server.message, "Connected", "declined: \(declines)")
        }
        XCTAssertFalse(first.disconnected)
    }

    func testStoppingTheServerReportsAuthorizedPhonesAsDisconnected() async throws {
        let fixture = try await startFixture()
        defer { fixture.stop() }
        var disconnected: [ControllerID] = []
        fixture.server.onControllerDisconnected = { disconnected.append($0) }
        try fixture.trust.remember(fingerprint: fixture.phone.fingerprint, name: "Saved phone")
        let (channel, traffic) = try fixture.connect()
        try await waitUntil { traffic.connected }
        channel.send(ReceiverPacket(hello: PairingHello(requestID: UUID(), displayName: "Test phone", requiresApproval: false)))
        try await waitUntil { traffic.decisions == [.accepted] }
        fixture.server.stop()
        XCTAssertEqual(disconnected, [ControllerID(fixture.phone.fingerprint)])
    }

    func testDeclineStaleApprovalAndCancellationNeverRememberUnknownPhone() async throws {
        let fixture = try await startFixture()
        defer { fixture.stop() }
        let (channel, traffic) = try fixture.connect()
        try await waitUntil { traffic.connected }
        let request = UUID()
        channel.send(ReceiverPacket(hello: PairingHello(requestID: request, displayName: "Test phone", requiresApproval: true)))
        try await waitUntil { traffic.decisions == [.waiting] }
        let approvalID = try XCTUnwrap(fixture.server.pending?.id)
        fixture.server.approvePending(requestID: UUID())
        XCTAssertTrue(fixture.trust.records.isEmpty)
        XCTAssertEqual(fixture.server.pending?.id, approvalID)
        fixture.server.declinePending(requestID: approvalID)
        try await waitUntil { traffic.disconnected }
        fixture.server.approvePending(requestID: approvalID)
        XCTAssertTrue(fixture.trust.records.isEmpty)
        XCTAssertFalse(traffic.decisions.contains(.accepted))

        let (cancelled, second) = try fixture.connect()
        try await waitUntil { second.connected }
        let cancelledID = UUID()
        cancelled.send(ReceiverPacket(hello: PairingHello(requestID: cancelledID, displayName: "Test phone", requiresApproval: true)))
        try await waitUntil { second.decisions == [.waiting] }
        let cancelledApprovalID = try XCTUnwrap(fixture.server.pending?.id)
        cancelled.cancel()
        try await waitUntil { fixture.server.pending == nil }
        fixture.server.approvePending(requestID: cancelledApprovalID)
        XCTAssertTrue(fixture.trust.records.isEmpty)
        XCTAssertTrue(second.statuses.isEmpty)
    }

    func testStaleApprovalTokenCannotAuthorizeReplacementReusingWireRequestID() async throws {
        let fixture = try await startFixture()
        defer { fixture.stop() }
        let wireRequestID = UUID()
        let (first, firstTraffic) = try fixture.connect()
        try await waitUntil { firstTraffic.connected }
        first.send(ReceiverPacket(hello: PairingHello(requestID: wireRequestID, displayName: "First phone", requiresApproval: true)))
        try await waitUntil { firstTraffic.decisions == [.waiting] }
        let staleApprovalID = try XCTUnwrap(fixture.server.pending?.id)
        first.cancel()
        try await waitUntil { fixture.server.pending == nil }

        let replacementIdentity = try DeviceIdentity.load(namespace: "org.openscreen.tests.approval.replacement-phone")
        XCTAssertNotEqual(replacementIdentity.fingerprint, fixture.phone.fingerprint)
        let (replacement, traffic) = try fixture.connect(identity: replacementIdentity)
        try await waitUntil { traffic.connected }
        replacement.send(ReceiverPacket(hello: PairingHello(requestID: wireRequestID, displayName: "Replacement phone", requiresApproval: true)))
        try await waitUntil { traffic.decisions == [.waiting] }
        let currentApprovalID = try XCTUnwrap(fixture.server.pending?.id)
        XCTAssertNotEqual(currentApprovalID, staleApprovalID)
        fixture.server.approvePending(requestID: staleApprovalID)
        fixture.server.declinePending(requestID: staleApprovalID)
        XCTAssertEqual(fixture.server.pending?.id, currentApprovalID)
        XCTAssertTrue(fixture.trust.records.isEmpty)
        XCTAssertTrue(traffic.statuses.isEmpty)

        fixture.server.approvePending(requestID: currentApprovalID)
        try await waitUntil { traffic.decisions == [.waiting, .accepted] && !traffic.statuses.isEmpty }
        XCTAssertTrue(fixture.trust.contains(fingerprint: replacementIdentity.fingerprint))
        XCTAssertFalse(fixture.trust.contains(fingerprint: fixture.phone.fingerprint))
        XCTAssertEqual(traffic.packets.compactMap(\.approval).last?.requestID, wireRequestID)
    }

    func testRevocationClosesAuthorizedCertificateAndReconnectRequiresApproval() async throws {
        let fixture = try await startFixture()
        defer { fixture.stop() }
        try fixture.trust.remember(fingerprint: fixture.phone.fingerprint, name: "Saved phone")
        let (channel, traffic) = try fixture.connect()
        try await waitUntil { traffic.connected }
        channel.send(ReceiverPacket(hello: PairingHello(requestID: UUID(), displayName: "Test phone", requiresApproval: false)))
        try await waitUntil { traffic.decisions == [.accepted] }
        fixture.server.forget(fingerprint: fixture.phone.fingerprint)
        try await waitUntil { traffic.disconnected }
        XCTAssertTrue(fixture.trust.records.isEmpty)
        channel.send(ReceiverPacket(command: .play))
        let (reconnect, second) = try fixture.connect()
        try await waitUntil { second.connected }
        reconnect.send(ReceiverPacket(hello: PairingHello(requestID: UUID(), displayName: "Test phone", requiresApproval: false)))
        try await waitUntil { second.decisions == [.waiting] }
        XCTAssertTrue(fixture.commands.isEmpty)
        XCTAssertTrue(second.statuses.isEmpty)
    }

    func testPrematureControlMalformedHelloAndCrossRolePacketsDisconnectWithoutTrust() async throws {
        let fixture = try await startFixture()
        defer { fixture.stop() }
        let request = UUID()
        let badPackets = [
            ReceiverPacket(command: .play),
            ReceiverPacket(status: ReceiverStatus(phase: "Forged")),
            ReceiverPacket(hello: PairingHello(protocolVersion: 1, requestID: request, displayName: "Test phone", requiresApproval: true)),
            ReceiverPacket(hello: PairingHello(requestID: request, displayName: "", requiresApproval: true)),
            ReceiverPacket(approval: PairingResponse(requestID: request, decision: .accepted, receiverFingerprint: fixture.tv.fingerprint, name: "Forged TV")),
            ReceiverPacket(hello: PairingHello(requestID: request, displayName: "Test phone", requiresApproval: true), command: .pause)
        ]
        for packet in badPackets {
            let (channel, traffic) = try fixture.connect()
            try await waitUntil { traffic.connected }
            channel.send(packet)
            try await waitUntil { traffic.disconnected }
            XCTAssertTrue(traffic.statuses.isEmpty)
            XCTAssertFalse(traffic.decisions.contains(.accepted))
        }
        XCTAssertTrue(fixture.commands.isEmpty)
        XCTAssertTrue(fixture.trust.records.isEmpty)
        XCTAssertNil(fixture.server.pending)
    }

    func testExpiredApprovalDisconnectsAndLateAllowCannotAuthorize() async throws {
        let fixture = try await startFixture()
        defer { fixture.stop() }
        let (channel, traffic) = try fixture.connect()
        try await waitUntil { traffic.connected }
        let request = UUID()
        channel.send(ReceiverPacket(hello: PairingHello(requestID: request, displayName: "Test phone", requiresApproval: true)))
        try await waitUntil { traffic.decisions == [.waiting] }
        let approvalID = try XCTUnwrap(fixture.server.pending?.id)
        // Exercise the actual production deadline without changing the transport API.
        try await Task.sleep(for: .seconds(31))
        try await waitUntil { traffic.disconnected && fixture.server.pending == nil }
        fixture.server.approvePending(requestID: approvalID)
        channel.send(ReceiverPacket(command: .play))
        XCTAssertTrue(fixture.trust.records.isEmpty)
        XCTAssertTrue(fixture.commands.isEmpty)
        XCTAssertTrue(traffic.statuses.isEmpty)
        XCTAssertFalse(traffic.decisions.contains(.accepted))
    }

    func testMediaCommandWhileAwaitingApprovalClosesUnauthorizedConnection() async throws {
        let fixture = try await startFixture()
        defer { fixture.stop() }
        let (channel, traffic) = try fixture.connect()
        try await waitUntil { traffic.connected }
        let request = UUID()
        channel.send(ReceiverPacket(hello: PairingHello(requestID: request, displayName: "Test phone", requiresApproval: true)))
        try await waitUntil { traffic.decisions == [.waiting] }
        let approvalID = try XCTUnwrap(fixture.server.pending?.id)
        channel.send(ReceiverPacket(command: .play))
        try await waitUntil { traffic.disconnected && fixture.server.pending == nil }
        fixture.server.approvePending(requestID: approvalID)
        XCTAssertTrue(fixture.commands.isEmpty)
        XCTAssertTrue(fixture.trust.records.isEmpty)
        XCTAssertTrue(traffic.statuses.isEmpty)
        XCTAssertFalse(traffic.decisions.contains(.accepted))
    }

    func testDuplicateHelloCannotReplacePendingApprovalTarget() async throws {
        let fixture = try await startFixture()
        defer { fixture.stop() }
        let (channel, traffic) = try fixture.connect()
        try await waitUntil { traffic.connected }
        let request = UUID()
        channel.send(ReceiverPacket(hello: PairingHello(requestID: request, displayName: "First request", requiresApproval: true)))
        try await waitUntil { traffic.decisions == [.waiting] }
        let approvalID = try XCTUnwrap(fixture.server.pending?.id)
        channel.send(ReceiverPacket(hello: PairingHello(requestID: UUID(), displayName: "Replacement request", requiresApproval: false)))
        try await waitUntil { traffic.disconnected && fixture.server.pending == nil }
        fixture.server.approvePending(requestID: approvalID)
        XCTAssertTrue(fixture.trust.records.isEmpty)
        XCTAssertFalse(traffic.decisions.contains(.accepted))
    }

    func testTrustCapacityFailureDeclinesAndDoesNotAuthorize() async throws {
        let fixture = try await startFixture()
        defer { fixture.stop() }
        for digit in 0..<8 {
            try fixture.trust.remember(fingerprint: String(repeating: String(digit), count: 64), name: "Reserved fixture")
        }
        let saved = fixture.trust.records
        let (channel, traffic) = try fixture.connect()
        try await waitUntil { traffic.connected }
        let request = UUID()
        channel.send(ReceiverPacket(hello: PairingHello(requestID: request, displayName: "Test phone", requiresApproval: true)))
        try await waitUntil { traffic.decisions == [.waiting] }
        let approvalID = try XCTUnwrap(fixture.server.pending?.id)
        fixture.server.approvePending(requestID: approvalID)
        try await waitUntil { traffic.disconnected }
        XCTAssertEqual(fixture.trust.records, saved)
        XCTAssertFalse(traffic.decisions.contains(.accepted))
        XCTAssertTrue(traffic.statuses.isEmpty)
        XCTAssertTrue(fixture.commands.isEmpty)
    }

    func testMissingClientCertificateCannotRequestApprovalOrReceiveStatus() async throws {
        let fixture = try await startFixture()
        defer { fixture.stop() }
        let serverPresentedCertificate = expectation(description: "Client reached the fixture TLS server certificate")
        let tls = NWProtocolTLS.Options()
        sec_protocol_options_set_min_tls_protocol_version(tls.securityProtocolOptions, .TLSv13)
        sec_protocol_options_set_max_tls_protocol_version(tls.securityProtocolOptions, .TLSv13)
        // Deliberately trust the fixture server without presenting any local certificate.
        sec_protocol_options_set_verify_block(tls.securityProtocolOptions, { @Sendable _, _, complete in
            serverPresentedCertificate.fulfill()
            complete(true)
        }, DispatchQueue(label: "OpenScreen.tests.missing-certificate"))
        let parameters = NWParameters(tls: tls, tcp: NWProtocolTCP.Options())
        let port = try XCTUnwrap(NWEndpoint.Port(rawValue: try XCTUnwrap(fixture.server.port)))
        let connection = NWConnection(host: "127.0.0.1", port: port, using: parameters)
        let rejected = expectation(description: "TLS peer without a client certificate is rejected")
        rejected.assertForOverFulfill = false
        connection.stateUpdateHandler = { state in
            switch state {
            case .failed, .waiting:
                rejected.fulfill()
            case .ready:
                // TLS 1.3 can make the client locally ready before the server processes
                // client authentication. Attempt a hello; the TV must never expose approval.
                let hello = ReceiverPacket(hello: PairingHello(requestID: UUID(), displayName: "No certificate", requiresApproval: true))
                guard let bytes = try? ReceiverWire.encode(hello) else { return }
                connection.send(content: bytes, completion: .contentProcessed { _ in })
                connection.receive(minimumIncompleteLength: 1, maximumLength: ReceiverWire.maximum) { data, _, complete, error in
                    XCTAssertTrue(data?.isEmpty != false, "An unauthenticated client must receive no approval or playback data")
                    if complete || error != nil { rejected.fulfill() }
                }
            default: break
            }
        }
        connection.start(queue: .main)
        defer { connection.cancel() }
        // This is a raw connection: no SecureReceiverChannel handshake timer can
        // manufacture the rejection this assertion expects.
        await fulfillment(of: [serverPresentedCertificate, rejected], timeout: 90)
        XCTAssertNil(fixture.server.pending)
        XCTAssertTrue(fixture.trust.records.isEmpty)
        XCTAssertTrue(fixture.commands.isEmpty)
    }

    func testWrongCertificatePinFailsBeforeHello() async throws {
        let fixture = try await startFixture()
        defer { fixture.stop() }
        let wrongPin = String(repeating: fixture.tv.fingerprint.first == "0" ? "1" : "0", count: 64)
        let (_, traffic) = try fixture.connect(pin: wrongPin)
        try await waitUntil { traffic.disconnected }
        XCTAssertFalse(traffic.connected)
        XCTAssertTrue(traffic.packets.isEmpty)
        XCTAssertNil(fixture.server.pending)
        XCTAssertTrue(fixture.trust.records.isEmpty)
    }

    func testIdentityAndTrustSurviveReloadAndRejectInvalidRecords() throws {
        let namespace = "org.openscreen.tests.approval.persistence"
        let first = try DeviceIdentity.load(namespace: namespace)
        let second = try DeviceIdentity.load(namespace: namespace)
        XCTAssertEqual(first.fingerprint, second.fingerprint)
        let store = try DeviceTrustStore(namespace: namespace)
        defer { try? store.forgetAll() }
        try store.forgetAll()
        try store.remember(fingerprint: first.fingerprint, name: "Fixture TV")
        let reloaded = try DeviceTrustStore(namespace: namespace)
        XCTAssertEqual(reloaded.records, store.records)
        XCTAssertThrowsError(try reloaded.remember(fingerprint: "invalid", name: "Fixture TV"))
        XCTAssertThrowsError(try reloaded.remember(fingerprint: first.fingerprint, name: "\n"))
        XCTAssertEqual(try DeviceTrustStore(namespace: namespace).records, store.records)
        try reloaded.forget(fingerprint: first.fingerprint)
        XCTAssertTrue(try DeviceTrustStore(namespace: namespace).records.isEmpty)
    }

    func testBroadcastStatusSkipsProvidersWhenNoClientsConnected() throws {
        let fixture = try ApprovalFixture()
        defer { fixture.stop() }
        var statusReads = 0
        var viewerReads = 0
        fixture.server.statusProvider = {
            statusReads += 1
            return ReceiverStatus(phase: "Idle", queueCount: 0)
        }
        fixture.server.viewerStatusProvider = { _ in
            viewerReads += 1
            return ReceiverStatus(phase: "Idle", queueCount: 0)
        }
        fixture.server.broadcastStatus()
        XCTAssertEqual(statusReads, 0)
        XCTAssertEqual(viewerReads, 0)
    }

    func testMultiFieldPacketDisconnectsClientWithoutApprovalOrCommandExecution() async throws {
        let fixture = try await startFixture()
        defer { fixture.stop() }
        let (channel, traffic) = try fixture.connect()
        try await waitUntil { traffic.connected }
        channel.send(ReceiverPacket(
            hello: PairingHello(requestID: UUID(), displayName: "Dual", requiresApproval: true),
            command: .play
        ))
        try await waitUntil { traffic.disconnected }
        XCTAssertNil(fixture.server.pending)
        XCTAssertTrue(fixture.commands.isEmpty)
        XCTAssertTrue(traffic.decisions.isEmpty)
    }

    func testDisplayNameSanitizesControlsAndBoundsUTF8Bytes() async throws {
        let rawName = "\u{0000}\nLiving\u{001F} " + String(repeating: "🎬", count: 20)
        let fixture = try await startFixture(displayName: rawName)
        defer { fixture.stop() }
        try fixture.trust.remember(fingerprint: fixture.phone.fingerprint, name: "Phone")
        let (channel, traffic) = try fixture.connect()
        try await waitUntil { traffic.connected }
        channel.send(ReceiverPacket(hello: PairingHello(requestID: UUID(), displayName: "Phone", requiresApproval: false)))
        try await waitUntil { traffic.decisions == [.accepted] }
        let advertised = try XCTUnwrap(traffic.packets.compactMap { $0.approval?.name }.first)
        XCTAssertTrue(advertised.hasPrefix("Living "))
        XCTAssertLessThanOrEqual(advertised.utf8.count, 64)
        XCTAssertFalse(advertised.unicodeScalars.contains { CharacterSet.controlCharacters.contains($0) })
        fixture.stop()

        let fallbackFixture = try await startFixture(displayName: "\n\r\t\u{0000}")
        defer { fallbackFixture.stop() }
        try fallbackFixture.trust.remember(fingerprint: fallbackFixture.phone.fingerprint, name: "Phone")
        let (fallbackChannel, fallbackTraffic) = try fallbackFixture.connect()
        try await waitUntil { fallbackTraffic.connected }
        fallbackChannel.send(ReceiverPacket(hello: PairingHello(requestID: UUID(), displayName: "Phone", requiresApproval: false)))
        try await waitUntil { fallbackTraffic.decisions == [.accepted] }
        XCTAssertEqual(fallbackTraffic.packets.compactMap { $0.approval?.name }.first, "OpenScreen TV")
    }

    private func startFixture(displayName: String = "Approval fixture") async throws -> ApprovalFixture {
        let fixture = try ApprovalFixture(displayName: displayName)
        fixture.server.start()
        do { try await waitUntil { fixture.server.isListening && fixture.server.port != nil } }
        catch { fixture.stop(); throw error }
        return fixture
    }

    private func waitUntil(_ condition: () -> Bool, file: StaticString = #filePath, line: UInt = #line) async throws {
        for _ in 0..<100 {
            if condition() { return }
            try await Task.sleep(for: .milliseconds(50))
        }
        XCTFail("Mutual TLS approval fixture did not reach expected state", file: file, line: line)
        throw NSError(domain: "ApprovalPairingFixture", code: 1)
    }
}
