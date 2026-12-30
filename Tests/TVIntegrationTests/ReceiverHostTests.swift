import XCTest
import AVFoundation
import Network
import CastCore
@testable import OpenScreenTV

@MainActor
final class ReceiverHostTests: XCTestCase {
    func testReceiverAllowsUserSelectedHTTPMedia() {
        let transport = Bundle.main.object(forInfoDictionaryKey: "NSAppTransportSecurity") as? [String: Any]
        XCTAssertEqual(transport?["NSAllowsArbitraryLoadsForMedia"] as? Bool, true, "Receiver must match the sender's accepted HTTP-media contract")
    }

    func testBrokenMediaFailureRetainsQueueAndExplicitRemovalRecoversPlayback() async throws {
        try await assertFailureAndRecovery(path: "broken.mp4")
    }

    func testExpiredMediaFailureRetainsQueueAndExplicitRemovalRecoversPlayback() async throws {
        try await assertFailureAndRecovery(path: "expired.mp4")
    }

    private func assertFailureAndRecovery(path: String) async throws {
        let host = ReceiverHost(legacyPairingForTests: true)
        host.observeEnd()
        defer { host.revoke() }
        let failedURL = try XCTUnwrap(URL(string: "http://127.0.0.1:8765/\(path)"))
        let playableURL = try XCTUnwrap(URL(string: "http://127.0.0.1:8765/media/sample.mp4"))
        host.execute(.load(failedURL, title: "Unavailable"))
        host.execute(.enqueue(playableURL, title: "Playable"))
        let failedItem = try XCTUnwrap(host.player.currentItem)
        let failedID = try XCTUnwrap(host.status().currentID)
        for _ in 0..<100 where failedItem.status == .unknown {
            try await Task.sleep(for: .milliseconds(100))
        }
        XCTAssertEqual(failedItem.status, .failed, "The real fixture must fail in AVPlayer")
        XCTAssertEqual(host.status().phase, "Failed")
        XCTAssertNotNil(host.status().message)
        XCTAssertEqual(host.status().currentID, failedID)
        XCTAssertEqual(host.status().queueCount, 2, "Failure must not silently discard or advance the queue")

        host.execute(.retryCurrent)
        let retryItem = try XCTUnwrap(host.player.currentItem)
        XCTAssertFalse(retryItem === failedItem, "Retry must create a fresh player item")
        XCTAssertEqual(host.status().currentID, failedID)
        for _ in 0..<100 where retryItem.status == .unknown {
            try await Task.sleep(for: .milliseconds(100))
        }
        XCTAssertEqual(retryItem.status, .failed, "The expired or malformed source remains unavailable on retry")
        XCTAssertEqual(host.status().phase, "Failed")
        XCTAssertEqual(host.status().queueCount, 2)

        host.execute(.removeCurrent)
        let recoveryItem = try XCTUnwrap(host.player.currentItem)
        XCTAssertFalse(recoveryItem === retryItem)
        XCTAssertNotEqual(host.status().currentID, failedID)
        XCTAssertEqual(host.status().currentTitle, "Playable")
        XCTAssertEqual(host.status().queueCount, 1)
        for _ in 0..<100 {
            if recoveryItem.status == .failed || host.player.currentTime().seconds > 0.2 { break }
            try await Task.sleep(for: .milliseconds(100))
        }
        XCTAssertEqual(recoveryItem.status, .readyToPlay, "Removing the failed source must load the queued video")
        XCTAssertGreaterThan(host.player.currentTime().seconds, 0.2, "Recovery must produce actual advancing playback")
        XCTAssertEqual(host.status().phase, "Playing")
        XCTAssertNil(host.status().message)
    }

    private func source(_ name: String) throws -> URL {
        // Reserved loopback discard port: no external media or personal infrastructure.
        try XCTUnwrap(URL(string: "http://127.0.0.1:9/\(name).mp4"))
    }
    func testRevocationClosesAuthenticatedConnection() async throws {
        let host = ReceiverHost(legacyPairingForTests: true)
        host.start()
        defer { host.revoke() }
        for _ in 0..<150 where host.listeningPort == nil { try await Task.sleep(for: .milliseconds(20)) }
        let port = try XCTUnwrap(host.listeningPort, host.message)
        XCTAssertNotEqual(port, .any, "Port zero is not a listening endpoint")
        let key = try XCTUnwrap(PairingSecret.decode(host.code))
        let connected = expectation(description: "Authenticated host connection")
        let disconnected = expectation(description: "Host revocation closes client")
        let channel = SecureReceiverChannel(connection: NWConnection(host: "127.0.0.1", port: port, using: SecureReceiverChannel.parameters(key: key)))
        channel.onState = { state in
            if state == "Connected" { connected.fulfill() }
            if state.hasPrefix("Disconnected") { disconnected.fulfill() }
        }
        channel.start()
        defer { channel.cancel() }
        await fulfillment(of: [connected], timeout: 5)
        host.revoke()
        await fulfillment(of: [disconnected], timeout: 5)
    }
    func testAuthenticatedChannelSurvivesExpiryButNewAdmissionsAndOldKeyAreRejected() async throws {
        let host = ReceiverHost(legacyPairingForTests: true)
        host.start()
        defer { host.revoke() }
        for _ in 0..<150 where host.listeningPort == nil { try await Task.sleep(for: .milliseconds(20)) }
        let expiredPort = try XCTUnwrap(host.listeningPort, host.message)
        let oldKey = try XCTUnwrap(PairingSecret.decode(host.code))
        let connected = expectation(description: "Initial authenticated connection")
        let channel = SecureReceiverChannel(connection: NWConnection(host: "127.0.0.1", port: expiredPort, using: SecureReceiverChannel.parameters(key: oldKey)))
        channel.onState = { if $0 == "Connected" { connected.fulfill() } }
        let admitted = expectation(description: "Host authenticated and admitted the channel")
        var admissionReceived = false
        channel.onPacket = { packet in
            if packet.status != nil, !admissionReceived { admissionReceived = true; admitted.fulfill() }
        }
        channel.start()
        defer { channel.cancel() }
        await fulfillment(of: [connected], timeout: 5)
        channel.send(ReceiverPacket(command: .status))
        await fulfillment(of: [admitted], timeout: 5)

        host.expirePairingCode()
        XCTAssertNil(host.listeningPort)
        XCTAssertTrue(host.code.isEmpty)
        let receivedStatus = expectation(description: "Established channel still accepts commands after expiry")
        var statusReceived = false
        channel.onPacket = { packet in
            if packet.status?.currentTitle == "After expiry", !statusReceived {
                statusReceived = true
                receivedStatus.fulfill()
            }
        }
        channel.send(ReceiverPacket(command: .load(try source("expired-channel"), title: "After expiry")))
        await fulfillment(of: [receivedStatus], timeout: 5)
        XCTAssertEqual(host.status().currentTitle, "After expiry")

        let newAdmission = NWConnection(host: "127.0.0.1", port: expiredPort, using: SecureReceiverChannel.parameters(key: oldKey))
        newAdmission.start(queue: .main)
        defer { newAdmission.cancel() }
        for _ in 0..<100 {
            switch newAdmission.state {
            case .waiting, .failed: break
            default: try await Task.sleep(for: .milliseconds(20)); continue
            }
            break
        }
        switch newAdmission.state {
        case .waiting, .failed: break
        default: XCTFail("Expired listener must reject new admissions")
        }

        host.start()
        for _ in 0..<150 where host.listeningPort == nil { try await Task.sleep(for: .milliseconds(20)) }
        let rotatedPort = try XCTUnwrap(host.listeningPort, host.message)
        XCTAssertNotEqual(PairingSecret.decode(host.code), oldKey)
        let rejected = expectation(description: "Rotated receiver rejects the previous key")
        let stale = SecureReceiverChannel(connection: NWConnection(host: "127.0.0.1", port: rotatedPort, using: SecureReceiverChannel.parameters(key: oldKey)))
        var rejectedOnce = false
        stale.onState = { state in
            XCTAssertNotEqual(state, "Connected", "Previous code cannot authenticate after rotation")
            if state.hasPrefix("Disconnected"), !rejectedOnce { rejectedOnce = true; rejected.fulfill() }
        }
        stale.start()
        defer { stale.cancel() }
        // Failed PSK handshakes can remain in Network.framework's waiting state;
        // the production channel's 12-second authentication deadline closes them.
        await fulfillment(of: [rejected], timeout: 15)
    }
    func testExpiryPreservesCurrentItemAndQueue() throws {
        let host = ReceiverHost(legacyPairingForTests: true)
        host.start()
        defer { host.revoke() }
        host.execute(.load(try source("first"), title: "First"))
        host.execute(.enqueue(try source("second"), title: "Second"))
        let item = try XCTUnwrap(host.player.currentItem)
        let before = host.status()
        host.expirePairingCode()
        XCTAssertTrue(host.code.isEmpty)
        XCTAssertTrue(host.player.currentItem === item)
        XCTAssertEqual(host.status().queueCount, 2)
        XCTAssertEqual(host.status().currentID, before.currentID)
        let revision = host.sessionAuthority.revision
        host.execute(.next)
        XCTAssertEqual(host.status().currentTitle, "Second")
        XCTAssertEqual(host.status().queueCount, 2)
        XCTAssertEqual(host.sessionAuthority.playbackIndex, 1)
        XCTAssertGreaterThan(host.sessionAuthority.revision.value, revision.value)
        XCTAssertNil(host.sessionAuthority.activeControllerID)
    }
    func testRevocationStopsPlaybackButRetainsQueueForExplicitRetry() throws {
        let host = ReceiverHost(legacyPairingForTests: true)
        host.start()
        host.execute(.load(try source("first"), title: "First"))
        let before = host.status()
        host.revoke()
        XCTAssertTrue(host.code.isEmpty)
        XCTAssertNil(host.player.currentItem)
        XCTAssertEqual(host.status().queueCount, 1)
        XCTAssertEqual(host.status().currentID, before.currentID)
    }
    func testEndNotificationAdvancesOnceAndStaleEndCannotSkip() async throws {
        let host = ReceiverHost(legacyPairingForTests: true)
        host.observeEnd()
        defer { host.revoke() }
        host.execute(.load(try source("first"), title: "First"))
        host.execute(.enqueue(try source("second"), title: "Second"))
        host.execute(.enqueue(try source("third"), title: "Third"))
        let first = try XCTUnwrap(host.player.currentItem)
        NotificationCenter.default.post(name: .AVPlayerItemDidPlayToEndTime, object: first)
        try await Task.sleep(for: .milliseconds(30))
        XCTAssertEqual(host.status().currentTitle, "Second")
        NotificationCenter.default.post(name: .AVPlayerItemDidPlayToEndTime, object: first)
        try await Task.sleep(for: .milliseconds(30))
        XCTAssertEqual(host.status().currentTitle, "Second")
        XCTAssertEqual(host.status().queueCount, 3)
    }
    private func fixture(_ query: String) throws -> URL {
        try XCTUnwrap(URL(string: "http://127.0.0.1:8765/media/sample.mp4?\(query)"))
    }

    private func wait(for stage: String, seconds: TimeInterval = 60, until condition: () -> Bool) async throws {
        let deadline = Date().addingTimeInterval(seconds)
        while !condition(), Date() < deadline { try await Task.sleep(for: .milliseconds(100)) }
        XCTAssertTrue(condition(), stage)
    }

    func testReplayedLastVideoContinuesWithOneAddedLater() async throws {
        let host = ReceiverHost(legacyPairingForTests: true)
        host.observeEnd()
        defer { host.revoke() }
        host.execute(.load(try fixture("replayed"), title: "First"))
        let first = try XCTUnwrap(host.player.currentItem)
        try await wait(for: "First ended") { host.status().phase == "Ended" }

        host.execute(.seek(0))
        host.execute(.play)
        try await wait(for: "First replays") { host.status().phase == "Playing" && host.player.currentTime().seconds < 6 }
        host.execute(.enqueue(try fixture("added"), title: "Second"))
        XCTAssertTrue(host.player.currentItem === first, "An addition must not skip a video that is still playing")
        XCTAssertEqual(host.status().currentTitle, "First")

        try await wait(for: "Second plays after the replay") {
            host.status().currentTitle == "Second" && host.player.currentTime().seconds > 0.2 && host.status().phase == "Playing"
        }
        XCTAssertEqual(host.status().queueCount, 2)
    }

    func testVideoAddedAfterTheEndStartsAtOnce() async throws {
        let host = ReceiverHost(legacyPairingForTests: true)
        host.observeEnd()
        defer { host.revoke() }
        let phone = ControllerID("phone")
        host.executeSessionCommand(.load(try fixture("ended"), title: "First"), controllerID: phone, metadata: nil)
        try await wait(for: "First ended") { host.status().phase == "Ended" }

        let response = try XCTUnwrap(host.executeSessionCommand(
            .enqueue(try fixture("late"), title: "Second"), controllerID: phone, metadata: nil))
        XCTAssertEqual(host.status().currentTitle, "Second")
        XCTAssertEqual(response.outcome, .applied)
        XCTAssertEqual(response.snapshot.revision, host.sessionAuthority.revision, "The phone must learn the revision after the advance")
        try await wait(for: "Second plays") { host.status().phase == "Playing" && host.player.currentTime().seconds > 0.2 }
    }

    func testRetryPreservesIdentityAndRemovalChangesCurrentItem() throws {
        let host = ReceiverHost(legacyPairingForTests: true)
        defer { host.revoke() }
        host.execute(.load(try source("first"), title: "First"))
        host.execute(.enqueue(try source("second"), title: "Second"))
        let firstID = host.status().currentID
        host.execute(.retryCurrent)
        XCTAssertEqual(host.status().currentID, firstID)
        XCTAssertEqual(host.status().queueCount, 2)
        host.execute(.removeCurrent)
        XCTAssertEqual(host.status().currentTitle, "Second")
        XCTAssertEqual(host.status().queueCount, 1)
    }

    func testJumpKeepsTheQueueAndRemovingAnotherItemKeepsTheVideo() throws {
        let host = ReceiverHost(legacyPairingForTests: true)
        defer { host.revoke() }
        for (index, name) in ["A", "B", "C"].enumerated() {
            host.execute(index == 0 ? .load(try source(name), title: name) : .enqueue(try source(name), title: name))
        }
        let ids = try (0..<3).map { try XCTUnwrap(host.sessionAuthority.itemID(at: $0)) }
        host.execute(.playItem(ids[2]))
        XCTAssertEqual(host.status().currentTitle, "C")
        host.execute(.playItem(ids[0]))
        XCTAssertEqual(host.status().currentTitle, "A")
        XCTAssertEqual(host.status().queueCount, 3)
        let playing = try XCTUnwrap(host.player.currentItem)
        XCTAssertEqual((playing.asset as? AVURLAsset)?.url, try source("A"))

        host.execute(.playItem(ids[0]))
        XCTAssertTrue(host.player.currentItem === playing, "Jumping to the current video must not restart it")
        host.execute(.removeItem(ids[1]))
        XCTAssertTrue(host.player.currentItem === playing, "Removing another video must not interrupt this one")
        XCTAssertEqual(host.status().queueCount, 2)

        host.execute(.removeItem(ids[0]))
        XCTAssertEqual(host.status().currentTitle, "C")
        XCTAssertEqual((host.player.currentItem?.asset as? AVURLAsset)?.url, try source("C"))
        host.execute(.enqueue(try source("D"), title: "D"))
        let last = try XCTUnwrap(host.sessionAuthority.itemID(at: 1))
        host.execute(.playItem(last))
        let playingLast = try XCTUnwrap(host.player.currentItem)
        host.execute(.removeItem(ids[2]))
        XCTAssertTrue(host.player.currentItem === playingLast, "Removing an earlier video must not restart this one")
        XCTAssertEqual(host.status().currentTitle, "D")
        XCTAssertEqual(host.status().queueCount, 1)
        host.execute(.removeItem(last))
        XCTAssertNil(host.player.currentItem)
        XCTAssertEqual(host.status().queueCount, 0)
    }

    func testChosenSubtitleShowsAndTheNextVideoStartsOnItsOwnDefault() async throws {
        SubtitleSource.allowsLocalFixtures = true
        defer { SubtitleSource.allowsLocalFixtures = false }
        let host = ReceiverHost(legacyPairingForTests: true)
        host.observeEnd()
        defer { host.revoke() }
        let tracks = try ["en", "es"].map {
            ReceiverSubtitle(url: try XCTUnwrap(URL(string: "http://127.0.0.1:8765/media/captions-\($0).vtt")), language: $0, label: $0)
        }
        let long = try XCTUnwrap(URL(string: "http://127.0.0.1:8765/media/long.m3u8"))
        host.execute(.load(long, title: "First", subtitles: tracks))
        host.execute(.enqueue(try fixture("second"), title: "Second", subtitles: tracks))
        host.execute(.enqueue(try fixture("third"), title: "Third"))
        try await wait(for: "First track shows") { host.activeSubtitleText == "English fixture caption" }
        XCTAssertEqual(host.selectedSubtitleIndex, 0)
        let first = try XCTUnwrap(host.sessionAuthority.currentItemID)

        host.execute(.selectSubtitle(1, itemID: first))
        XCTAssertEqual(host.selectedSubtitleIndex, 1)
        try await wait(for: "Second track shows") { host.activeSubtitleText == "Subtítulo de prueba" }
        host.execute(.selectSubtitle(nil, itemID: first))
        XCTAssertNil(host.activeSubtitleText)
        XCTAssertNil(host.selectedSubtitleIndex)

        host.execute(.pause)
        try await wait(for: "Paused") { host.player.timeControlStatus == .paused }
        host.execute(.selectSubtitle(1, itemID: first))
        try await wait(for: "A track chosen while paused shows at once") { host.activeSubtitleText == "Subtítulo de prueba" }
        host.execute(.play)

        host.execute(.next)
        XCTAssertEqual(host.selectedSubtitleIndex, 0, "A choice belongs to one video")
        host.execute(.selectSubtitle(1, itemID: first))
        XCTAssertEqual(host.selectedSubtitleIndex, 0, "A late choice for the previous video must not change this one")
        try await wait(for: "The next video shows its first track") { host.activeSubtitleText == "English fixture caption" }
        host.execute(.next)
        XCTAssertNil(host.selectedSubtitleIndex)
        XCTAssertNil(host.activeSubtitleText)
    }

    func testLargestStatusFitsOneFrameAndTheQueueListFollowsTheCurrentVideo() throws {
        let host = ReceiverHost(legacyPairingForTests: true)
        defer { host.revoke() }
        XCTAssertEqual(host.status().queue, ReceiverQueueWindow(firstIndex: 0, items: []), "An empty list still tells the phone it can use item commands")
        let phone = ControllerID(String(repeating: "f", count: 64))
        func send(_ command: ReceiverCommand) -> SessionResponse? {
            host.executeSessionCommand(command, controllerID: phone, metadata: nil)
        }
        let tracks = try (0..<16).map {
            ReceiverSubtitle(url: try XCTUnwrap(URL(string: "https://example.org/\($0).vtt")), language: "en", label: String(repeating: "l", count: 128))
        }
        func title(_ index: Int) -> String { "\(index) " + String(repeating: "t", count: 2_040) }
        for index in 0..<100 {
            let url = try source("item-\(index)")
            let response = send(index == 0 ? .load(url, title: title(index), subtitles: tracks)
                                : .enqueue(url, title: title(index), subtitles: tracks))
            XCTAssertEqual(response?.outcome, .applied)
        }

        for (target, firstIndex) in [(0, 0), (50, 38), (99, 75)] {
            _ = send(.playItem(try XCTUnwrap(host.sessionAuthority.itemID(at: target))))
            let status = host.status(viewer: phone)
            let queue = try XCTUnwrap(status.queue)
            XCTAssertEqual(queue.firstIndex, firstIndex)
            XCTAssertEqual(queue.items.count, 25)
            XCTAssertEqual(queue.items[target - firstIndex].id, status.currentID)
            XCTAssertTrue(queue.items.allSatisfy { $0.title.count == 80 })
            XCTAssertEqual(status.queueCount, 100)
        }
        for index in 0..<3 { _ = send(.addView(try source("view-\(index)"), title: title(index))) }
        let response = try XCTUnwrap(send(.pause))
        let status = host.status(viewer: phone)
        XCTAssertEqual(status.tiles?.count, 4)
        let sent = try ReceiverWire.encode(ReceiverPacket(status: status, sessionResponse: SessionResponseWire(from: response)))
        let received = try XCTUnwrap(JSONDecoder().decode(ReceiverPacket.self, from: sent.dropFirst(4)).status)
        XCTAssertEqual(received.queueCount, 100)
        XCTAssertEqual(received.subtitles?.count, 16)
        XCTAssertEqual(received.tiles?.count, 4)
        XCTAssertTrue(received.queue?.items.contains { $0.id == status.currentID } == true, "The current video is the last one to leave the list")
    }

    func testOnlyTheOwnerSeesPrivateQueueTitlesAndSubtitleLabels() throws {
        let host = ReceiverHost(legacyPairingForTests: true)
        defer { host.revoke() }
        let owner = ControllerID("owner")
        let track = ReceiverSubtitle(url: try XCTUnwrap(URL(string: "https://example.org/secret.vtt")), language: "en", label: "Secret label")
        host.executeSessionCommand(.load(try source("private"), title: "Secret", isPrivate: true, subtitles: [track]), controllerID: owner, metadata: nil)
        host.executeSessionCommand(.enqueue(try source("public"), title: "Public", subtitles: [track]), controllerID: owner, metadata: nil)

        let mine = host.status(viewer: owner)
        XCTAssertEqual(mine.queue?.items.map(\.title), ["Secret", "Public"])
        XCTAssertEqual(mine.subtitles, [ReceiverSubtitleLabel(label: "Secret label", language: "en")])
        XCTAssertEqual(mine.selectedSubtitle, 0)

        let theirs = host.status(viewer: ControllerID("other"))
        XCTAssertEqual(theirs.queue?.items.map(\.title), ["Private source", "Public"])
        XCTAssertEqual(theirs.queue?.items.map(\.id), mine.queue?.items.map(\.id))
        XCTAssertNil(theirs.subtitles)
        XCTAssertNil(theirs.selectedSubtitle)
        let wire = String(decoding: try JSONEncoder().encode(theirs), as: UTF8.self)
        XCTAssertFalse(wire.contains("Secret"))
    }

    func testSessionAuthorityEnforcesControllerOwnershipAndPrivacy() throws {
        let host = ReceiverHost(legacyPairingForTests: true)
        defer { host.revoke() }

        let controllerA = ControllerID("fingerprint-a")
        let controllerB = ControllerID("fingerprint-b")
        let privateURL = try source("private")
        let subURL = try XCTUnwrap(URL(string: "https://blocked.local/sub.vtt"))
        let subtitle = ReceiverSubtitle(url: subURL, language: "en", label: "English", format: "vtt")

        let loadResp = host.executeSessionCommand(
            .load(privateURL, title: "Private", isPrivate: true, subtitles: [subtitle]),
            controllerID: controllerA,
            metadata: nil
        )
        guard case .applied = loadResp?.outcome else {
            return XCTFail("Expected controller A load to succeed")
        }
        XCTAssertEqual(host.sessionAuthority.activeControllerID, controllerA)
        XCTAssertEqual(host.sessionAuthority.queue.current?.isPrivate, true)
        XCTAssertEqual(host.sessionAuthority.queue.current?.subtitles.count, 1)

        let conflictResp = host.executeSessionCommand(.pause, controllerID: controllerB, metadata: nil)
        XCTAssertEqual(
            conflictResp?.outcome,
            .rejected(.controllerConflict(activeController: controllerA, requestingController: controllerB))
        )

        let takeoverMeta = SessionCommandMetadata(
            sessionID: host.sessionAuthority.sessionID,
            expectedRevision: nil,
            operationID: OperationID(),
            takeover: true
        )
        let takeoverResp = host.executeSessionCommand(
            .enqueue(try source("public"), title: "Public"),
            controllerID: controllerB,
            metadata: takeoverMeta
        )
        guard case .applied = takeoverResp?.outcome else {
            return XCTFail("Expected controller B takeover to succeed")
        }
        XCTAssertEqual(host.sessionAuthority.activeControllerID, controllerB)
        XCTAssertEqual(host.status().queueCount, 1, "Takeover must clear previous controller's private items")
        XCTAssertEqual(host.status().currentTitle, "Public")
    }

    func testSeekWhilePausedImmediatelyUpdatesActiveSubtitle() async throws {
        SubtitleSource.allowsLocalFixtures = true
        defer { SubtitleSource.allowsLocalFixtures = false }
        let host = ReceiverHost(legacyPairingForTests: true)
        defer { host.revoke() }
        let track = ReceiverSubtitle(
            url: try XCTUnwrap(URL(string: "http://127.0.0.1:8765/media/captions-en.vtt")),
            language: "en",
            label: "English"
        )
        let long = try XCTUnwrap(URL(string: "http://127.0.0.1:8765/media/long.m3u8"))
        host.execute(.load(long, title: "Captioned", subtitles: [track]))
        try await wait(for: "Caption loaded and ready") {
            host.activeSubtitleText == "English fixture caption"
                && (host.player.currentItem?.duration.seconds.isFinite == true)
        }

        host.execute(.pause)
        try await wait(for: "Paused") { host.player.timeControlStatus == .paused }

        // Simulate being outside the 20-minute caption window while paused.
        host.showSubtitle(at: 1201)
        XCTAssertNil(host.activeSubtitleText)

        // Seeking back into the cue window must immediately refresh activeSubtitleText even while paused.
        host.execute(.seek(1))
        XCTAssertEqual(host.activeSubtitleText, "English fixture caption")
    }

    func testStartApprovalLoadsIdentityAndTrustRecordsOffMainActor() async throws {
        final class ThreadProbe: @unchecked Sendable {
            private let lock = NSLock()
            private var identityMain: Bool?
            private var trustMain: Bool?

            func recordIdentity(_ isMain: Bool) { lock.withLock { identityMain = isMain } }
            func recordTrust(_ isMain: Bool) { lock.withLock { trustMain = isMain } }
            var results: (identity: Bool?, trust: Bool?) { lock.withLock { (identityMain, trustMain) } }
        }

        let probe = ThreadProbe()
        let trusted = TrustedDevice(
            fingerprint: String(repeating: "a", count: 64),
            name: "Paired Phone",
            approvedAt: Date()
        )
        let host = ReceiverHost(
            identityLoader: { _ in
                probe.recordIdentity(Thread.isMainThread)
                return try DeviceIdentity.ephemeral(commonName: "OpenScreen Test TV")
            },
            trustRecordsLoader: { _ in
                probe.recordTrust(Thread.isMainThread)
                return [trusted]
            }
        )
        defer { host.revoke() }

        host.start()
        try await wait(for: "Approval server installed") { host.approvalServer != nil }
        let results = probe.results
        XCTAssertEqual(results.identity, false)
        XCTAssertEqual(results.trust, false)
        XCTAssertEqual(host.pairedDevices.map(\.fingerprint), [trusted.fingerprint])
    }

    func testStatusViewerMultiviewRedactionPreservesPublicTitlesAndRedactsOnlyPrivateTiles() throws {
        let host = ReceiverHost()
        defer { host.revoke() }
        let owner = ControllerID("owner-phone")
        let guest = ControllerID("guest-phone")
        let publicURL = try source("public-cam")
        let privateURL = try source("private-cam")

        host.executeSessionCommand(.addView(publicURL, title: "Lobby Cam", isPrivate: false), controllerID: owner, metadata: nil)
        XCTAssertEqual(host.status(viewer: guest).tiles?.map(\.title), ["Lobby Cam"])

        host.executeSessionCommand(.addView(privateURL, title: "Private Cam", isPrivate: true), controllerID: owner, metadata: nil)
        XCTAssertEqual(host.status(viewer: nil).tiles?.map(\.title), ["Lobby Cam", "Private Cam"])
        XCTAssertEqual(host.status(viewer: owner).tiles?.map(\.title), ["Lobby Cam", "Private Cam"])
        XCTAssertEqual(host.status(viewer: guest).tiles?.map(\.title), ["Lobby Cam", "Private source"])
    }

    func testShowSubtitleWithEmptyCuesKeepsSubtitleNilAndTracksHasMediaAcrossCommands() throws {
        let host = ReceiverHost()
        defer { host.revoke() }
        let owner = ControllerID("owner-phone")
        let clipURL = try source("clip")

        XCTAssertFalse(host.hasMedia)
        host.showSubtitle(at: 12.5)
        XCTAssertNil(host.activeSubtitleText)

        host.executeSessionCommand(.load(clipURL, title: "Clip"), controllerID: owner, metadata: nil)
        XCTAssertTrue(host.hasMedia)
        host.executeSessionCommand(.pause, controllerID: owner, metadata: nil)
        XCTAssertTrue(host.hasMedia)
        host.executeSessionCommand(.stop, controllerID: owner, metadata: nil)
        XCTAssertFalse(host.hasMedia)
    }
}
