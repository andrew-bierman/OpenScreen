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
        let model = NativeReceiverModel()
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
    private func waitUntil(_ condition: () -> Bool) async throws {
        for _ in 0..<150 {
            if condition() { return }
            try await Task.sleep(for: .milliseconds(100))
        }
        XCTFail("Actual Bonjour/TLS sender fixture did not reach expected state")
        throw NSError(domain: "ReceiverModelFixtureTimeout", code: 1)
    }
}
