import XCTest
import Network
import CastCore
@testable import OpenScreen

@MainActor
private final class ReceiverPeerObservation {
    var channel: SecureReceiverChannel?
    var commands: [ReceiverCommand] = []
}

@MainActor
final class NativeReceiverModelTests: XCTestCase {
    func testConnectionSurvivesBrowsingAndControlsUseExistingAuthenticatedSession() async throws {
        let secret = try PairingSecret()
        let peer = ReceiverPeerObservation()
        let listener = try NWListener(using: SecureReceiverChannel.parameters(key: secret.bytes), on: .any)
        let name = "OpenScreen test \(UUID().uuidString)"
        listener.service = NWListener.Service(name: name, type: ReceiverWire.service)
        listener.newConnectionHandler = { connection in
            Task { @MainActor in
                let channel = SecureReceiverChannel(connection: connection)
                peer.channel = channel
                channel.onPacket = { packet in
                    if let command = packet.command { peer.commands.append(command) }
                    channel.send(ReceiverPacket(status: ReceiverStatus(phase: "Playing", multiviewLimit: 4)))
                }
                channel.start()
            }
        }
        listener.start(queue: .main)
        let model = NativeReceiverModel(mode: .legacyTest)
        defer { model.cancelPairing(); model.stopDiscovery(); peer.channel?.cancel(); listener.cancel() }
        model.search()
        try await waitUntil { model.destinations.contains { NativeReceiverModel.name($0) == name } }
        model.selected = model.destinations.first { NativeReceiverModel.name($0) == name }
        model.code = secret.code
        model.pair()
        try await waitUntil { model.connected && model.status?.multiviewLimit == 4 }
        model.stopDiscovery()
        XCTAssertTrue(model.connected, "Dismissing source controls must preserve the authenticated session")
        let url = try XCTUnwrap(URL(string: "https://example.org/authorized.mp4"))
        model.send(.addView(url, title: "Second browser source"), isPrivate: true)
        try await waitUntil { peer.commands.contains(.addView(url, title: "Second browser source")) }
        XCTAssertTrue(model.code.isEmpty)
        XCTAssertTrue(model.hasPrivateSources)
        model.closePrivateSession()
        XCTAssertFalse(model.connected)
        XCTAssertNil(model.status)
        XCTAssertFalse(model.hasPrivateSources)
    }
    func testApprovalModelRequiresTVAllowAndRememberedReconnectDoesNotAutoplay() async throws {
        let phoneIdentityNamespace = "org.openscreen.tests.model.approval.phone"
        let phoneTrustNamespace = "org.openscreen.tests.model.approval.phone-trust"
        let phoneTrust = try DeviceTrustStore(namespace: phoneTrustNamespace)
        try phoneTrust.forgetAll()
        defer { try? phoneTrust.forgetAll() }
        let tvIdentity = try DeviceIdentity.load(namespace: "org.openscreen.tests.model.approval.tv")
        let tvTrust = try DeviceTrustStore(namespace: "org.openscreen.tests.model.approval.tv-trust", inMemory: true)
        let name = "OpenScreen approval \(UUID().uuidString)"
        let server = ReceiverApprovalServer(identity: tvIdentity, trustStore: tvTrust, displayName: name)
        let peer = ReceiverPeerObservation()
        let currentID = UUID()
        var fixtureStatus = ReceiverStatus(phase: "Idle", queueCount: 2, currentID: currentID)
        server.statusProvider = { fixtureStatus }
        server.onCommand = { command in
            peer.commands.append(command)
            if command == .pause { fixtureStatus.phase = "Paused" }
            return fixtureStatus
        }
        var model = NativeReceiverModel(identityNamespace: phoneIdentityNamespace, trustNamespace: phoneTrustNamespace)
        defer { model.cancelPairing(); model.stopDiscovery(); server.stop() }
        server.start()
        try await waitUntil { server.isListening }
        model.search()
        try await waitUntil { model.destinations.contains { NativeReceiverModel.name($0) == name } }
        XCTAssertTrue(server.isAdvertised, "A bound listener alone must not be reported as advertised")
        let destination = try XCTUnwrap(model.destinations.first { NativeReceiverModel.name($0) == name })
        model.connect(to: destination)
        try await waitUntil { server.pending != nil && model.awaitingApproval }
        let approval = try XCTUnwrap(server.pending)
        XCTAssertFalse(model.connected)
        XCTAssertNil(model.status)
        XCTAssertTrue(peer.commands.isEmpty, "Choosing a TV must not send control or load a source before approval")
        XCTAssertTrue(tvTrust.records.isEmpty)
        XCTAssertTrue(model.rememberedTVs.isEmpty)
        model.send(.play)
        XCTAssertTrue(peer.commands.isEmpty)

        server.approvePending(requestID: approval.id)
        try await waitUntil { model.connected && model.status?.currentID == currentID }
        XCTAssertFalse(model.awaitingApproval)
        XCTAssertEqual(model.status?.queueCount, 2)
        XCTAssertTrue(peer.commands.allSatisfy { $0 == .status }, "Approval may request status, but must never auto-load or play")
        XCTAssertTrue(tvTrust.contains(fingerprint: approval.fingerprint))
        XCTAssertTrue(try DeviceTrustStore(namespace: phoneTrustNamespace).contains(fingerprint: tvIdentity.fingerprint))
        model.send(.pause)
        try await waitUntil { peer.commands.contains(.pause) && model.status?.phase == "Paused" }
        model.cancelPairing()
        model.stopDiscovery()
        XCTAssertFalse(model.connected)
        XCTAssertNil(model.status)

        let commandsBeforeReconnect = peer.commands.count
        model = NativeReceiverModel(identityNamespace: phoneIdentityNamespace, trustNamespace: phoneTrustNamespace)
        XCTAssertEqual(model.rememberedTVs.map(\.fingerprint), [tvIdentity.fingerprint])
        model.search()
        try await waitUntil { model.destinations.contains { NativeReceiverModel.name($0) == name } }
        model.connect(to: try XCTUnwrap(model.destinations.first { NativeReceiverModel.name($0) == name }))
        try await waitUntil { model.connected && model.status?.currentID == currentID && model.status?.phase == "Paused" }
        XCTAssertNil(server.pending, "A recreated sender with persisted identity and trust must reconnect without TV approval")
        XCTAssertEqual(model.status?.queueCount, 2)
        XCTAssertTrue(peer.commands.dropFirst(commandsBeforeReconnect).allSatisfy { $0 == .status }, "Reconnection must retrieve status without auto-loading or starting playback")
        server.forget(fingerprint: approval.fingerprint)
        try await waitUntil { !model.connected && model.status == nil }
        XCTAssertFalse(tvTrust.contains(fingerprint: approval.fingerprint))
    }

    private func waitUntil(_ condition: () -> Bool) async throws {
        for _ in 0..<150 {
            if condition() { return }
            try await Task.sleep(for: .milliseconds(100))
        }
        XCTFail("Actual Bonjour/TLS sender fixture did not reach expected state")
        throw NSError(domain: "ReceiverModelFixtureTimeout", code: 1)
    }
}
