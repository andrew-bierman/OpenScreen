import XCTest
import Network
import CastCore
import CryptoKit
import Security
import SwiftASN1
import X509

@MainActor
private final class TVPeerState {
    var status: ReceiverStatus?
    var connected = false
    var statusRevision = 0
    var approval: PairingResponse?
}

@MainActor
final class MultiviewUITests: XCTestCase {
    func testActualGridKeepsFourLiveStreamsPlayingAcrossExpandAndRestore() async throws {
        let app = XCUIApplication()
        app.launchArguments = ["--ui-test-port", "48765"]
        app.launch()
        defer { app.terminate() }
        XCTAssertTrue(app.staticTexts["Ready to connect"].waitForExistence(timeout: 15))
        XCTAssertEqual(app.activityIndicators.count, 0)
        XCTAssertEqual(app.staticTexts.matching(NSPredicate(format: "label MATCHES %@", "[a-f0-9]{32}")).count, 0)
        let idle = XCTAttachment(screenshot: app.screenshot())
        idle.name = "Ready to connect - no code or empty player"
        idle.lifetime = .keepAlways
        add(idle)
        let identity = try ephemeralSenderIdentity()
        let requestID = UUID()
        let state = TVPeerState()
        // This UI fixture uses an explicit localhost port. Actual Bonjour discovery is covered
        // separately by app-hosted model tests and the coordinated simulator sender scenario.
        let parameters = SecureReceiverChannel.approvalParameters(identity: identity)
        let channel = SecureReceiverChannel(connection: NWConnection(host: "127.0.0.1", port: 48765, using: parameters))
        channel.onState = { value in
            if value == "Connected" {
                channel.send(ReceiverPacket(hello: PairingHello(requestID: requestID, displayName: "OpenScreen TV UI test", requiresApproval: true)))
            } else { state.connected = false }
        }
        channel.onPacket = { packet in
            if let approval = packet.approval {
                guard approval.isValid, approval.requestID == requestID,
                      approval.receiverFingerprint == channel.peerFingerprint else {
                    XCTFail("TV approval must match this request and the actual TLS certificate")
                    channel.cancel()
                    return
                }
                state.approval = approval
                state.connected = approval.decision == .accepted
            }
            if let status = packet.status { state.status = status; state.statusRevision += 1 }
        }
        channel.start()
        defer { channel.cancel() }
        try await waitUntil(stage: "TLS hello and waiting approval") { state.approval?.decision == .waiting }
        XCTAssertNil(state.status)
        let allow = app.buttons["Allow"].firstMatch
        XCTAssertTrue(allow.waitForExistence(timeout: 10))
        try await verifySafeApprovalFocus(app)
        // Capture via XCUIScreen to avoid an extra XCUIApplication accessibility snapshot, and
        // serialize/attach after selecting Allow so 4K PNG encoding cannot outrun the 30s approval expiry.
        let approvalScreenshot = XCUIScreen.main.screenshot()
        do {
            defer { attachScreenshot(approvalScreenshot, named: "Approve phone on TV") }
            try select(allow, moving: .right)
        }
        try await waitUntil(stage: "TV approval and authenticated status") { state.connected && state.status != nil }
        let fixtureBase = ProcessInfo.processInfo.environment["OPENSCREEN_FIXTURE_BASE_URL"] ?? "http://127.0.0.1:8765"
        for index in 0..<4 {
            let url = try XCTUnwrap(URL(string: "\(fixtureBase)/media/live.m3u8?ui=\(index)"))
            channel.send(ReceiverPacket(command: index == 0 ? .load(url, title: "Live \(index + 1)") : .addView(url, title: "Live \(index + 1)")))
        }
        // Long enough for a stalled live playlist to be reloaded on a slow simulator.
        try await waitUntil(attempts: 600, stage: "Four streams playing", detail: { tileSummary(state.status) }) { state.status?.tiles?.count == 4 && state.status?.tiles?.allSatisfy { $0.phase == "Playing" } == true }
        try await verifyVideoSurfaces(app, stage: "Initial grid", receiverSummary: { tileSummary(state.status) })
        let tiles = try XCTUnwrap(state.status?.tiles)
        XCTAssertEqual(tiles.filter(\.hasAudio).count, 1)
        let selected = try XCTUnwrap(tiles.last)
        channel.send(ReceiverPacket(command: .focusAudio(selected.id)))
        channel.send(ReceiverPacket(command: .expandView(selected.id)))
        try await waitUntil { state.status?.expandedTileID == selected.id && state.status?.tiles?.first(where: { $0.hasAudio })?.id == selected.id }
        channel.send(ReceiverPacket(command: .restoreGrid))
        try await waitUntil(stage: "Restored grid playing", detail: { tileSummary(state.status) }) { state.status?.expandedTileID == nil && state.status?.tiles?.allSatisfy { $0.phase == "Playing" } == true }
        XCTAssertTrue(app.buttons["Pause all"].exists)
        XCTAssertTrue(app.buttons["Exit Multiview"].exists)
        try await verifyVideoSurfaces(app, stage: "Restored grid", receiverSummary: { tileSummary(state.status) })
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
        try await waitUntil(attempts: 600, stage: "Menu-restored grid playing", detail: { tileSummary(state.status) }) { state.status?.expandedTileID == nil && state.status?.tiles?.allSatisfy { $0.phase == "Playing" } == true }
        try await verifyVideoSurfaces(app, stage: "Menu-restored grid", receiverSummary: { tileSummary(state.status) })
        // Back on the remote returns to the grid instead of leaving the app.
        channel.send(ReceiverPacket(command: .expandView(first.id)))
        try await waitUntil { state.status?.expandedTileID == first.id }
        XCTAssertTrue(grid.waitForExistence(timeout: 5))
        XCUIRemote.shared.press(.menu)
        try await waitUntil(attempts: 600, stage: "Back-restored grid playing", detail: { tileSummary(state.status) }) { state.status?.expandedTileID == nil && state.status?.tiles?.allSatisfy { $0.phase == "Playing" } == true }
        XCTAssertEqual(app.state, .runningForeground)
        // The receiver broadcasts once a second. Require twelve consecutive healthy samples within
        // a bounded window: a loaded runner's live HLS playlist reload can transiently move a tile
        // out of Playing, while genuinely broken playback never reaches or keeps the healthy bar.
        // Each sample still requires a fresh status arriving promptly (ten times the broadcast
        // interval), a connected peer, and four tiles.
        let requiredConsecutive = 12
        let deadline = ContinuousClock.now.advanced(by: .seconds(60))
        var consecutive = 0
        while consecutive < requiredConsecutive, ContinuousClock.now < deadline {
            let revision = state.statusRevision
            let started = ContinuousClock.now
            while state.statusRevision == revision, ContinuousClock.now - started < .seconds(10) {
                try await Task.sleep(for: .milliseconds(100))
            }
            XCTAssertTrue(state.connected)
            XCTAssertGreaterThan(state.statusRevision, revision, "No receiver status arrived within \(ContinuousClock.now - started); expected one about every second")
            XCTAssertEqual(state.status?.tiles?.count, 4, "Tile count changed while checking stability: \(tileSummary(state.status))")
            if state.status?.tiles?.allSatisfy({ $0.phase == "Playing" }) == true {
                consecutive += 1
            } else {
                consecutive = 0
            }
        }
        XCTAssertGreaterThanOrEqual(consecutive, requiredConsecutive, "Four tiles did not stay Playing for \(requiredConsecutive) consecutive status samples within 60s; last sample: \(tileSummary(state.status))")
        let attachment = XCTAttachment(screenshot: app.screenshot())
        attachment.name = "Four live Multiview tiles"
        attachment.lifetime = .keepAlways
        add(attachment)
        channel.send(ReceiverPacket(command: .exitMultiview))
        try await waitUntil(attempts: 600, stage: "Exit Multiview to single playback", detail: { "connected=\(state.connected) phase=\(state.status?.phase ?? "nil") tiles=[\(tileSummary(state.status))]" }) { state.status?.tiles == nil && state.status?.phase == "Playing" }
        let pairedPhones = app.descendants(matching: .any).matching(NSPredicate(format: "label == %@", "Paired phones")).firstMatch
        XCTAssertTrue(pairedPhones.waitForExistence(timeout: 5))
        try select(pairedPhones, moving: .down)
        let rowLabel = "Forget OpenScreen TV UI test (\(identity.fingerprint.prefix(6).uppercased()))"
        let forget = app.descendants(matching: .any).matching(NSPredicate(format: "label == %@", rowLabel)).firstMatch
        XCTAssertTrue(forget.waitForExistence(timeout: 5))
        try select(forget, moving: .down)
        let confirm = app.buttons["Forget Phone"].firstMatch
        XCTAssertTrue(confirm.waitForExistence(timeout: 10))
        let question = XCTAttachment(screenshot: app.screenshot())
        question.name = "Forget phone question"
        question.lifetime = .keepAlways
        add(question)
        let cancel = app.buttons["Cancel"].firstMatch
        try await waitUntil(stage: "Cancel has the first focus") {
            guard let focused = self.appFocusedButton(app) else { return false }
            return focused.label == "Cancel" || cancel.frame.contains(CGPoint(x: focused.frame.midX, y: focused.frame.midY))
        }
        // Another phone asks while this question is open. Its approval waits its turn and is not lost.
        let otherRequestID = UUID()
        let other = TVPeerState()
        let otherParameters = SecureReceiverChannel.approvalParameters(identity: try ephemeralSenderIdentity())
        let otherChannel = SecureReceiverChannel(connection: NWConnection(host: "127.0.0.1", port: 48765, using: otherParameters))
        otherChannel.onState = { value in
            guard value == "Connected" else { return }
            otherChannel.send(ReceiverPacket(hello: PairingHello(requestID: otherRequestID, displayName: "Second phone", requiresApproval: true)))
        }
        otherChannel.onPacket = { packet in if let approval = packet.approval { other.approval = approval } }
        let asked = ContinuousClock.now
        otherChannel.start()
        defer { otherChannel.cancel() }
        try await waitUntil(stage: "Second phone waiting") { other.approval?.decision == .waiting }
        XCTAssertTrue(confirm.exists, "A new request must not replace the open question")
        XCTAssertFalse(allow.exists)
        XCUIRemote.shared.press(.select)
        XCTAssertTrue(confirm.waitForNonExistence(timeout: 10))
        XCTAssertTrue(allow.waitForExistence(timeout: 10), "The waiting approval did not appear after the question closed")
        try await verifySafeApprovalFocus(app)
        XCUIRemote.shared.press(.select)
        try await waitUntil(stage: "Second phone declined") { other.approval?.decision == .declined }
        XCTAssertLessThan(ContinuousClock.now - asked, .seconds(30), "The request may have expired, which also reports declined")
        XCTAssertTrue(allow.waitForNonExistence(timeout: 10))
        let keptRevision = state.statusRevision
        try await waitUntil(stage: "Phone still connected after Cancel") { state.statusRevision > keptRevision + 1 }
        XCTAssertTrue(state.connected)
        try select(pairedPhones, moving: .down)
        XCTAssertTrue(forget.waitForExistence(timeout: 5))
        try select(forget, moving: .down)
        XCTAssertTrue(confirm.waitForExistence(timeout: 10))
        try select(confirm, moving: .up)
        try await waitUntil(stage: "Revoked sender disconnect") { !state.connected }
        XCTAssertFalse(app.otherElements["receiverReadyScreen"].exists, "Revoking this phone must retain TV-owned playback")
        XCTAssertFalse(app.staticTexts["Ready to connect"].exists, "Revoking this phone must not reset the player")
    }

    func testSubtitlesAndQueueCanBeChangedWithTheTVRemote() async throws {
        // The receiver reads fixture subtitles only on a simulator, from its own loopback address.
        #if targetEnvironment(simulator)
        let hasLoopbackFixtures = true
        #else
        let hasLoopbackFixtures = false
        #endif
        try XCTSkipUnless(hasLoopbackFixtures, "Fixture subtitles load only on a simulator.")
        let app = XCUIApplication()
        app.launchArguments = ["--ui-test-port", "48765", "--fixture-subtitles"]
        app.launch()
        defer { app.terminate() }
        XCTAssertTrue(app.staticTexts["Ready to connect"].waitForExistence(timeout: 15))
        let identity = try ephemeralSenderIdentity()
        let state = TVPeerState()
        let channel = try await approvedChannel(app, identity: identity, state: state)
        defer { channel.cancel() }

        let tracks = try [("en", "English"), ("es", "Spanish")].map { language, label in
            ReceiverSubtitle(url: try XCTUnwrap(URL(string: "http://127.0.0.1:8765/media/captions-\(language).vtt")), language: language, label: label)
        }
        for (index, title) in ["First", "Second"].enumerated() {
            let url = try XCTUnwrap(URL(string: "http://127.0.0.1:8765/media/long.m3u8?loops=150&video=\(index)"))
            channel.send(ReceiverPacket(command: index == 0 ? .load(url, title: title, subtitles: tracks) : .enqueue(url, title: title, subtitles: tracks)))
        }
        try await waitUntil(attempts: 600, stage: "First video plays with its first track") {
            state.status?.phase == "Playing" && state.status?.queueCount == 2 && state.status?.selectedSubtitle == 0
        }

        let subtitles = app.descendants(matching: .any).matching(identifier: "tvSubtitleMenu").firstMatch
        XCTAssertTrue(subtitles.waitForExistence(timeout: 10))
        try select(subtitles, moving: .down)
        let spanish = app.descendants(matching: .any).matching(NSPredicate(format: "label == %@", "Spanish (es)")).firstMatch
        XCTAssertTrue(spanish.waitForExistence(timeout: 5))
        try select(spanish, moving: .down)
        try await waitUntil(stage: "Phone learns the track chosen on the TV") { state.status?.selectedSubtitle == 1 }
        XCTAssertTrue(app.staticTexts["Subtítulo de prueba"].waitForExistence(timeout: 10))
        attachScreenshot(XCUIScreen.main.screenshot(), named: "Subtitles chosen on the TV")

        let next = app.descendants(matching: .any).matching(identifier: "tvNextVideo").firstMatch
        XCTAssertTrue(next.waitForExistence(timeout: 5))
        try select(next, moving: .right)
        try await waitUntil(stage: "Phone learns the video chosen on the TV") {
            state.status?.currentTitle == "Second" && state.status?.selectedSubtitle == 0
        }
        XCTAssertTrue(state.connected)

        // The TV keeps at most eight phones in its Keychain, so each run removes the one it paired.
        let pairedPhones = app.descendants(matching: .any).matching(NSPredicate(format: "label == %@", "Paired phones")).firstMatch
        XCTAssertTrue(pairedPhones.waitForExistence(timeout: 5))
        try select(pairedPhones, moving: .right)
        let rowLabel = "Forget OpenScreen TV UI test (\(identity.fingerprint.prefix(6).uppercased()))"
        let forget = app.descendants(matching: .any).matching(NSPredicate(format: "label == %@", rowLabel)).firstMatch
        XCTAssertTrue(forget.waitForExistence(timeout: 5))
        try select(forget, moving: .down)
        let confirm = app.buttons["Forget Phone"].firstMatch
        XCTAssertTrue(confirm.waitForExistence(timeout: 10))
        try select(confirm, moving: .up)
        try await waitUntil(stage: "Forgotten phone disconnects") { !state.connected }
    }

    func testApproveExternalSimulatorSender() async throws {
        guard ProcessInfo.processInfo.environment["OPENSCREEN_EXTERNAL_PHONE_TEST"] == "1" else {
            throw XCTSkip("Requires an explicitly coordinated simulator sender test.")
        }
        continueAfterFailure = false
        let app = XCUIApplication()
        app.launchArguments = ["--fixture-subtitles"]
        app.launch()
        defer { app.terminate() }
        let idle = app.staticTexts["Ready to connect"]
        XCTAssertTrue(idle.waitForExistence(timeout: 30), "TV app did not reach its idle screen")
        XCTAssertTrue(app.buttons["Try again"].waitForNonExistence(timeout: 25),
                      "TV Bonjour registration did not become ready")
        let allow = app.buttons["Allow"].firstMatch
        XCTAssertTrue(allow.waitForExistence(timeout: 660), "No real phone approval request arrived")
        try await verifySafeApprovalFocus(app)
        // Capture via XCUIScreen to avoid an extra XCUIApplication accessibility snapshot, and
        // serialize/attach after selecting Allow so 4K PNG encoding cannot outrun the 30s approval expiry.
        let approvalScreenshot = XCUIScreen.main.screenshot()
        do {
            defer { attachScreenshot(approvalScreenshot, named: "First phone approval on TV") }
            try select(allow, moving: .right)
        }
        let video = app.descendants(matching: .any)["receiverVideoPlayer"].firstMatch
        // The concurrent phone test performs approval status checks and screenshots before it sends
        // the load command that makes the TV show the video surface; budget for a loaded runner.
        XCTAssertTrue(video.waitForExistence(timeout: 180), "TV video surface did not appear")
        let playback = XCTAttachment(screenshot: app.screenshot())
        playback.name = "TV video surface"
        playback.lifetime = .keepAlways
        add(playback)
        let spanish = app.staticTexts["Subtítulo de prueba"]
        XCTAssertTrue(spanish.waitForExistence(timeout: 300), "The subtitles chosen on the phone did not appear")
        let subtitles = XCTAttachment(screenshot: app.screenshot())
        subtitles.name = "Subtitles chosen on the phone"
        subtitles.lifetime = .keepAlways
        add(subtitles)

        // The phone controls the queue, disconnects and reconnects without a question here.
        // Only after it forgets this TV does the next question arrive, and this time the answer is no.
        XCTAssertTrue(allow.waitForExistence(timeout: 900), "The forgotten phone did not ask again")
        try await verifySafeApprovalFocus(app)
        XCUIRemote.shared.press(.select)
        XCTAssertTrue(allow.waitForNonExistence(timeout: 10))
        XCTAssertTrue(idle.waitForExistence(timeout: 10), "Stopping from the phone must return the TV to its idle screen")
    }

    /// Connects a phone over TLS and approves it with the remote. Returns once the TV reports its status.
    private func approvedChannel(_ app: XCUIApplication, identity: DeviceIdentity, state: TVPeerState) async throws -> SecureReceiverChannel {
        let requestID = UUID()
        let parameters = SecureReceiverChannel.approvalParameters(identity: identity)
        let channel = SecureReceiverChannel(connection: NWConnection(host: "127.0.0.1", port: 48765, using: parameters))
        channel.onState = { [weak channel] value in
            if value == "Connected" {
                channel?.send(ReceiverPacket(hello: PairingHello(requestID: requestID, displayName: "OpenScreen TV UI test", requiresApproval: true)))
            } else { state.connected = false }
        }
        channel.onPacket = { packet in
            if let approval = packet.approval, approval.requestID == requestID {
                state.approval = approval
                state.connected = approval.decision == .accepted
            }
            if let status = packet.status { state.status = status; state.statusRevision += 1 }
        }
        channel.start()
        do {
            try await waitUntil(stage: "TLS hello and waiting approval") { state.approval?.decision == .waiting }
            let allow = app.buttons["Allow"].firstMatch
            XCTAssertTrue(allow.waitForExistence(timeout: 10))
            try await verifySafeApprovalFocus(app)
            try select(allow, moving: .right)
            try await waitUntil(stage: "TV approval and authenticated status") { state.connected && state.status != nil }
        } catch {
            channel.cancel()
            throw error
        }
        return channel
    }

    private func verifySafeApprovalFocus(_ app: XCUIApplication) async throws {
        let decline = app.buttons.matching(identifier: "Decline").firstMatch
        // The control behind the alert can keep focus for a moment while the alert appears.
        let deadline = ContinuousClock.now.advanced(by: .seconds(10))
        var matchedDetails: String?
        while ContinuousClock.now < deadline {
            if let focused = appFocusedButton(app) {
                let label = focused.label
                if label == "Decline" {
                    matchedDetails = "Focused: \(label)"
                    break
                }
                let frame = focused.frame
                if decline.exists {
                    let declineFrame = decline.frame
                    if declineFrame.contains(CGPoint(x: frame.midX, y: frame.midY)) {
                        matchedDetails = "Focused: \(label) \(frame)\nDecline: \(declineFrame) exists=true"
                        break
                    }
                }
            }
            try await Task.sleep(for: .milliseconds(100))
        }
        if let matchedDetails {
            let diagnostic = XCTAttachment(string: matchedDetails)
            diagnostic.name = "Initial approval focus"
            diagnostic.lifetime = .keepAlways
            add(diagnostic)
            return
        }
        let focused = try XCTUnwrap(appFocusedButton(app), "Nothing had focus")
        let declineExists = decline.exists
        let declineFrame = declineExists ? decline.frame : .null
        let focusedFrame = focused.frame
        let focusedLabel = focused.label
        let details = "Focused: \(focused.elementType.rawValue) \(focusedLabel) \(focusedFrame)\nDecline: \(declineFrame) exists=\(declineExists)"
        let diagnostic = XCTAttachment(string: details)
        diagnostic.name = "Initial approval focus"
        diagnostic.lifetime = .keepAlways
        add(diagnostic)
        let center = CGPoint(x: focusedFrame.midX, y: focusedFrame.midY)
        XCTAssertTrue(focusedLabel == "Decline" || (!declineFrame.isNull && declineFrame.contains(center)),
            "The first approval must initially focus Decline. " + details)
    }

    private func attachScreenshot(_ screenshot: XCUIScreenshot, named name: String) {
        let attachment = XCTAttachment(screenshot: screenshot)
        attachment.name = name
        attachment.lifetime = .keepAlways
        add(attachment)
    }

    /// UI-runner processes do not receive production Keychain access. This sender's key exists
    /// only for this TLS/UI scenario; app-hosted integration tests verify persistent identities.
    private func ephemeralSenderIdentity() throws -> DeviceIdentity {
        let attributes: [String: Any] = [
            kSecAttrKeyType as String: kSecAttrKeyTypeECSECPrimeRandom,
            kSecAttrKeySizeInBits as String: 256
        ]
        guard let key = SecKeyCreateRandomKey(attributes as CFDictionary, nil) else {
            throw DeviceTrustError.invalidIdentity
        }
        let signingKey = try Certificate.PrivateKey(key)
        let name = try DistinguishedName { CommonName("OpenScreen UI fixture") }
        let now = Date()
        let certificate = try Certificate(
            version: .v3, serialNumber: .init(), publicKey: signingKey.publicKey,
            notValidBefore: now.addingTimeInterval(-60),
            notValidAfter: now.addingTimeInterval(3600),
            issuer: name, subject: name, signatureAlgorithm: .ecdsaWithSHA256,
            extensions: try Certificate.Extensions {
                Critical(BasicConstraints.notCertificateAuthority)
                Critical(KeyUsage(digitalSignature: true))
                try ExtendedKeyUsage([.clientAuth])
            }, issuerPrivateKey: signingKey)
        var serializer = DER.Serializer()
        try serializer.serialize(certificate)
        let data = Data(serializer.serializedBytes)
        guard let reference = SecCertificateCreateWithData(nil, data as CFData),
              let identity = SecIdentityCreate(nil, reference, key) else {
            throw DeviceTrustError.invalidIdentity
        }
        let fingerprint = SHA256.hash(data: data).map { String(format: "%02x", $0) }.joined()
        return DeviceIdentity(identity: identity, fingerprint: fingerprint)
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
                if abs(dy) > max(10, focusedFrame.height / 2) {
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
        let focused = app.descendants(matching: .any)
            .matching(NSPredicate(format: "hasFocus == YES"))
            .firstMatch
        return focused.exists ? focused : nil
    }
    private func tileSummary(_ status: ReceiverStatus?) -> String {
        (status?.tiles ?? []).map { "\($0.title)=\($0.phase)\($0.message.map { " (\($0))" } ?? "")" }.joined(separator: ", ")
    }
    /// One XCUI query per poll. Each `value` read on a resolved element is another snapshot of a UI with
    /// four live video layers, which takes seconds on a loaded runner, so a per-element check polled
    /// 300 times spent minutes in snapshots instead of waiting a fixed time. The deadline is wall-clock.
    private func verifyVideoSurfaces(_ app: XCUIApplication, stage: String, receiverSummary: () -> String) async throws {
        let surfaces = app.descendants(matching: .any).matching(identifier: "multiviewVideoSurface")
        let ready = surfaces.matching(NSPredicate(format: "value == %@", "Video ready"))
        let deadline = ContinuousClock.now.advanced(by: .seconds(120))
        var consecutive = 0
        var final: [(frame: CGRect, value: String?)] = []
        while true {
            if ready.count == 4, surfaces.count == 4 { consecutive += 1 } else { consecutive = 0 }
            if consecutive >= 2 {
                // One snapshot feeds the assertions, so they cannot disagree with the poll that passed.
                final = surfaces.allElementsBoundByIndex.map { ($0.frame, $0.value as? String) }
                if final.count == 4, final.allSatisfy({ $0.value == "Video ready" }) { break }
                consecutive = 0
            }
            if ContinuousClock.now >= deadline {
                let values = surfaces.allElementsBoundByIndex.map { $0.value as? String ?? "missing" }.joined(separator: "/")
                let shot = XCTAttachment(screenshot: app.screenshot())
                shot.name = stage + " not ready"
                shot.lifetime = .keepAlways
                add(shot)
                XCTFail("Actual TV UI/receiver fixture did not reach expected state: \(stage) display readiness. receiver tiles: [\(receiverSummary())]; surfaces: \(surfaces.count) \(values)")
                throw NSError(domain: "TVUIFixtureTimeout", code: 1)
            }
            try await Task.sleep(for: .milliseconds(500))
        }
        let details = final.map { "\($0.frame) ready=\($0.value ?? "missing")" }.joined(separator: "\n")
        let diagnostic = XCTAttachment(string: details)
        diagnostic.name = stage + " layer bounds/readiness"
        diagnostic.lifetime = .keepAlways
        add(diagnostic)
        XCTAssertEqual(final.count, 4)
        for surface in final {
            XCTAssertGreaterThan(surface.frame.width, 200)
            XCTAssertGreaterThan(surface.frame.height, 250)
        }
    }
    private func waitUntil(attempts: Int = 200, stage: String = "TV playback or control", detail: () -> String = { "" }, _ condition: () -> Bool) async throws {
        for _ in 0..<attempts {
            if condition() { return }
            try await Task.sleep(for: .milliseconds(100))
        }
        XCTFail("Actual TV UI/receiver fixture did not reach expected state: \(stage). \(detail())")
        throw NSError(domain: "TVUIFixtureTimeout", code: 1)
    }
}
