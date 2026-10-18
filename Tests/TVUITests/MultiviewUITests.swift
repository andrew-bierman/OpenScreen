import XCTest
import Network
import CastCore

@MainActor
private final class TVPeerState {
    var destinations: [NWBrowser.Result] = []
    var status: ReceiverStatus?
    var connected = false
    var statusRevision = 0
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
        channel.onPacket = { if let status = $0.status { state.status = status; state.statusRevision += 1 } }
        channel.start()
        defer { channel.cancel(); app.terminate() }
        try await waitUntil { state.connected }
        let fixtureBase = ProcessInfo.processInfo.environment["OPENSCREEN_FIXTURE_BASE_URL"] ?? "http://127.0.0.1:8765"
        for index in 0..<4 {
            let url = try XCTUnwrap(URL(string: "\(fixtureBase)/media/live.m3u8?ui=\(index)"))
            channel.send(ReceiverPacket(command: index == 0 ? .load(url, title: "Live \(index + 1)") : .addView(url, title: "Live \(index + 1)")))
        }
        try await waitUntil { state.status?.tiles?.count == 4 && state.status?.tiles?.allSatisfy { $0.phase == "Playing" } == true }
        try await verifyVideoSurfaces(app, stage: "Initial grid")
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
        try await verifyVideoSurfaces(app, stage: "Restored grid")
        let first = try XCTUnwrap(tiles.first)
        let firstMenu = app.descendants(matching: .any).matching(identifier: "multiviewMenu-\(first.id.uuidString)").firstMatch
        XCTAssertTrue(firstMenu.waitForExistence(timeout: 5))
        try select(firstMenu, moving: .up)
        XCTAssertTrue(app.cells.firstMatch.waitForExistence(timeout: 5))
        XCUIRemote.shared.press(.select)
        try await waitUntil { state.status?.tiles?.first(where: { $0.hasAudio })?.id == first.id }
        try select(firstMenu, moving: .up)
        XCTAssertTrue(app.cells.firstMatch.waitForExistence(timeout: 5))
        XCUIRemote.shared.press(.down)
        XCUIRemote.shared.press(.select)
        try await waitUntil { state.status?.expandedTileID == first.id }
        let grid = app.buttons["Return to grid"]
        XCTAssertTrue(grid.waitForExistence(timeout: 5))
        try select(grid, moving: .down)
        try await waitUntil { state.status?.expandedTileID == nil }
        try await verifyVideoSurfaces(app, stage: "Menu-restored grid")
        for _ in 0..<8 {
            let revision = state.statusRevision
            try await Task.sleep(for: .seconds(2))
            XCTAssertTrue(state.connected)
            XCTAssertGreaterThan(state.statusRevision, revision)
            XCTAssertEqual(state.status?.tiles?.count, 4)
            XCTAssertTrue(state.status?.tiles?.allSatisfy { $0.phase == "Playing" } == true)
        }
        let attachment = XCTAttachment(screenshot: app.screenshot())
        attachment.name = "Four live Multiview tiles"
        attachment.lifetime = .keepAlways
        add(attachment)
        channel.send(ReceiverPacket(command: .exitMultiview))
        try await waitUntil { state.status?.tiles == nil }
    }
    private func select(_ element: XCUIElement, moving fallback: XCUIRemote.Button) throws {
        guard element.exists else {
            XCTFail("Native TV control was not present")
            throw NSError(domain: "TVUIFocusTimeout", code: 2)
        }
        for _ in 0..<12 {
            if element.hasFocus {
                XCUIRemote.shared.press(.select)
                return
            }
            let focused = appFocusedButton(XCUIApplication())
            let direction: XCUIRemote.Button
            if let focused {
                let targetFrame = element.frame
                let focusedFrame = focused.frame
                if targetFrame.contains(CGPoint(x: focusedFrame.midX, y: focusedFrame.midY)) {
                    XCUIRemote.shared.press(.select)
                    return
                }
                let dx = targetFrame.midX - focusedFrame.midX
                let dy = targetFrame.midY - focusedFrame.midY
                if abs(dy) > max(10, focused.frame.height / 2) {
                    direction = dy < 0 ? .up : .down
                } else if abs(dx) > 10 {
                    direction = dx < 0 ? .left : .right
                } else { direction = fallback }
            } else { direction = fallback }
            XCUIRemote.shared.press(direction)
        }
        XCTFail("Native TV control did not receive focus")
        throw NSError(domain: "TVUIFocusTimeout", code: 1)
    }
    private func appFocusedButton(_ app: XCUIApplication) -> XCUIElement? {
        app.descendants(matching: .any).allElementsBoundByIndex.first(where: \.hasFocus)
    }
    private func verifyVideoSurfaces(_ app: XCUIApplication, stage: String) async throws {
        let surfaces = app.descendants(matching: .any).matching(identifier: "multiviewVideoSurface")
        try await Task.sleep(for: .seconds(2))
        let details = surfaces.allElementsBoundByIndex.map { "\($0.frame) ready=\($0.value as? String ?? "missing")" }.joined(separator: "\n")
        let diagnostic = XCTAttachment(string: details)
        diagnostic.name = stage + " layer bounds/readiness"
        diagnostic.lifetime = .keepAlways
        add(diagnostic)
        XCTAssertEqual(surfaces.count, 4)
        for surface in surfaces.allElementsBoundByIndex {
            XCTAssertGreaterThan(surface.frame.width, 200)
            XCTAssertGreaterThan(surface.frame.height, 250)
            XCTAssertEqual(surface.value as? String, "Video ready")
        }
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
