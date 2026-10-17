import XCTest
import Network
import CastCore

@MainActor
private final class TVPeerState {
    var destinations: [NWBrowser.Result] = []
    var status: ReceiverStatus?
    var connected = false
}

@MainActor
final class MultiviewUITests: XCTestCase {
    func testActualGridKeepsFourLiveStreamsPlayingAcrossExpandAndRestore() async throws {
        let app = XCUIApplication()
        app.launch()
        let codeText = app.staticTexts.matching(NSPredicate(format: "label MATCHES %@", "[a-f0-9]{32}")).firstMatch
        XCTAssertTrue(codeText.waitForExistence(timeout: 15))
        let key = try XCTUnwrap(PairingSecret.decode(codeText.label))
        let state = TVPeerState()
        let browser = NWBrowser(for: .bonjour(type: ReceiverWire.service, domain: nil), using: .tcp)
        browser.browseResultsChangedHandler = { results, _ in
            Task { @MainActor in state.destinations = Array(results) }
        }
        browser.start(queue: .main)
        defer { browser.cancel() }
        try await waitUntil { !state.destinations.isEmpty }
        let endpoint = try XCTUnwrap(state.destinations.first?.endpoint)
        let channel = SecureReceiverChannel(connection: NWConnection(to: endpoint, using: SecureReceiverChannel.parameters(key: key)))
        channel.onState = { state.connected = $0 == "Connected" }
        channel.onPacket = { if let status = $0.status { state.status = status } }
        channel.start()
        defer { channel.cancel(); app.terminate() }
        try await waitUntil { state.connected }
        for index in 0..<4 {
            let url = try XCTUnwrap(URL(string: "http://127.0.0.1:8765/media/live.m3u8?ui=\(index)"))
            channel.send(ReceiverPacket(command: index == 0 ? .load(url, title: "Live \(index + 1)") : .addView(url, title: "Live \(index + 1)")))
        }
        try await waitUntil { state.status?.tiles?.count == 4 && state.status?.tiles?.allSatisfy { $0.phase == "Playing" } == true }
        let tiles = try XCTUnwrap(state.status?.tiles)
        XCTAssertEqual(tiles.filter(\.hasAudio).count, 1)
        let selected = try XCTUnwrap(tiles.last)
        channel.send(ReceiverPacket(command: .focusAudio(selected.id)))
        channel.send(ReceiverPacket(command: .expandView(selected.id)))
        try await waitUntil { state.status?.expandedTileID == selected.id && state.status?.tiles?.first(where: { $0.hasAudio })?.id == selected.id }
        channel.send(ReceiverPacket(command: .restoreGrid))
        try await waitUntil { state.status?.expandedTileID == nil && state.status?.tiles?.allSatisfy { $0.phase == "Playing" } == true }
        XCTAssertTrue(app.buttons["Pause all"].exists)
        XCTAssertTrue(app.buttons["Exit Multiview"].exists)
        let attachment = XCTAttachment(screenshot: app.screenshot())
        attachment.name = "Four live Multiview tiles"
        attachment.lifetime = .keepAlways
        add(attachment)
        channel.send(ReceiverPacket(command: .exitMultiview))
        try await waitUntil { state.status?.tiles == nil }
    }
    private func waitUntil(_ condition: () -> Bool) async throws {
        for _ in 0..<200 {
            if condition() { return }
            try await Task.sleep(for: .milliseconds(100))
        }
        XCTFail("Actual TV UI/receiver fixture did not reach expected state")
        throw NSError(domain: "TVUIFixtureTimeout", code: 1)
    }
}
