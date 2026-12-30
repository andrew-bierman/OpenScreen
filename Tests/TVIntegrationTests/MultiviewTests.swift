import XCTest
import AVFoundation
import CastCore
import Observation
@testable import OpenScreenTV

private final class ObservationFlag: @unchecked Sendable {
    private let lock = NSLock()
    private var triggered = false
    func mark() { lock.withLock { triggered = true } }
    var isTriggered: Bool { lock.withLock { triggered } }
}

@MainActor
final class MultiviewTests: XCTestCase {
    private func source(_ query: String) throws -> URL {
        try XCTUnwrap(URL(string: "http://127.0.0.1:8765/media/sample.mp4?\(query)"))
    }
    func testPrivateCleanupDuringMultiviewDoesNotStartTheHiddenQueuePlayer() throws {
        let host = ReceiverHost(legacyPairingForTests: true)
        defer { host.revoke() }
        let owner = ControllerID("owner")
        func send(_ command: ReceiverCommand) { host.executeSessionCommand(command, controllerID: owner, metadata: nil) }
        let next = try source("next")
        send(.load(try source("private"), title: "Private", isPrivate: true))
        send(.enqueue(next, title: "Public next"))
        send(.addView(try source("tile"), title: "Public tile"))
        XCTAssertEqual(host.multiview.tiles.count, 2)

        host.controllerDisconnected(owner)
        XCTAssertEqual(host.multiview.tiles.count, 1)
        XCTAssertNil(host.player.currentItem, "The grid hides the queue player, so it must stay idle")

        host.executeLocal(.exitMultiview)
        XCTAssertEqual((host.player.currentItem?.asset as? AVURLAsset)?.url, next)
    }
    func testFourStreamsAdvanceWithOneAudioAndIndependentControls() async throws {
        let host = ReceiverHost(legacyPairingForTests: true)
        defer { host.revoke() }
        host.execute(.load(try source("main"), title: "Main"))
        let original = try XCTUnwrap(host.player.currentItem)
        for index in 1...3 { host.execute(.addView(try source("tile=\(index)"), title: "Tile \(index)")) }
        XCTAssertTrue(host.player.currentItem === original, "Entering Multiview must not reload the first player")
        XCTAssertEqual(host.multiview.tiles.count, 4)
        for _ in 0..<100 {
            if host.multiview.tiles.allSatisfy({ $0.player.currentTime().seconds > 0.2 }) { break }
            try await Task.sleep(for: .milliseconds(100))
        }
        for tile in host.multiview.tiles {
            XCTAssertEqual(tile.player.currentItem?.status, .readyToPlay)
            XCTAssertGreaterThan(tile.player.currentTime().seconds, 0.2)
        }
        host.execute(.addView(try source("fifth"), title: "Fifth"))
        XCTAssertEqual(host.multiview.tiles.count, 4)
        XCTAssertNotNil(host.status().message)
        let last = try XCTUnwrap(host.multiview.tiles.last)
        host.execute(.focusAudio(last.id))
        XCTAssertEqual(host.multiview.tiles.filter { !$0.player.isMuted }.map(\.id), [last.id])
        host.execute(.expandView(last.id))
        XCTAssertEqual(host.status().expandedTileID, last.id)
        host.execute(.restoreGrid)
        XCTAssertNil(host.status().expandedTileID)
        host.execute(.removeView(last.id))
        XCTAssertNil(last.player.currentItem)
        XCTAssertEqual(host.multiview.tiles.filter { !$0.player.isMuted }.count, 1)
        host.execute(.focusAudio(last.id))
        XCTAssertNotEqual(host.multiview.audioFocusID, last.id)
        host.execute(.exitMultiview)
        XCTAssertTrue(host.multiview.tiles.isEmpty)
        XCTAssertTrue(host.player.currentItem === original)
        XCTAssertFalse(host.player.isMuted)
    }

    /// Receiver-side regression guard for the grid UI test: expanding one tile and restoring the grid
    /// must leave every player and item in place (no reload) and every live playhead advancing.
    /// It does not cover the SwiftUI layer detach and reattach; only the UI test exercises that.
    func testLiveTilesKeepAdvancingAcrossExpandAndRestore() async throws {
        let host = ReceiverHost(legacyPairingForTests: true)
        defer { host.revoke() }
        let run = UUID().uuidString
        let urls = try (0..<4).map { try XCTUnwrap(URL(string: "http://127.0.0.1:8765/media/live.m3u8?run=\(run)&tile=\($0)")) }
        host.execute(.load(urls[0], title: "Live 1"))
        for index in 1...3 { host.execute(.addView(urls[index], title: "Live \(index + 1)")) }
        await wait { host.multiview.statuses().count == 4 && host.multiview.statuses().allSatisfy { $0.phase == "Playing" } }
        XCTAssertEqual(host.multiview.tiles.count, 4)
        XCTAssertTrue(host.multiview.statuses().allSatisfy { $0.phase == "Playing" }, "Tiles never all reached Playing: \(host.multiview.statuses().map(\.phase))")
        let tiles = host.multiview.tiles
        let items = tiles.map { $0.player.currentItem }
        let selected = try XCTUnwrap(tiles.last)
        host.execute(.expandView(selected.id))
        XCTAssertEqual(host.status().expandedTileID, selected.id)
        host.execute(.restoreGrid)
        XCTAssertNil(host.status().expandedTileID)
        for (tile, item) in zip(tiles, items) {
            XCTAssertTrue(tile.player.currentItem === item, "\(tile.title) was reloaded by expand/restore")
        }
        let before = tiles.map { $0.player.currentTime().seconds }
        XCTAssertTrue(before.allSatisfy(\.isFinite), "Playhead not finite before sampling: \(before)")
        await wait(seconds: 60) {
            zip(before, tiles).allSatisfy { $1.player.currentTime().seconds > $0 + 1 }
        }
        for (start, tile) in zip(before, tiles) {
            let now = tile.player.currentTime().seconds
            XCTAssertTrue(now.isFinite, "\(tile.title) playhead is not finite")
            XCTAssertGreaterThan(now, start + 1, "\(tile.title) stopped advancing after restore")
            XCTAssertEqual(ReceiverPlaybackStatus.observe(tile.player).phase, "Playing")
        }
    }

    private func liveGrid(_ host: ReceiverHost, count: Int = 4) async throws {
        let run = UUID().uuidString
        let urls = try (0..<count).map { try XCTUnwrap(URL(string: "http://127.0.0.1:8765/media/live.m3u8?run=\(run)&tile=\($0)")) }
        host.execute(.load(urls[0], title: "Live 1"))
        for index in 1..<count { host.execute(.addView(urls[index], title: "Live \(index + 1)")) }
        await wait { host.multiview.statuses().count == count && host.multiview.statuses().allSatisfy { $0.phase == "Playing" } }
        XCTAssertEqual(host.multiview.statuses().map(\.phase), Array(repeating: "Playing", count: count))
        host.multiview.resumeChecks = [.milliseconds(200), .milliseconds(400)]
    }
    /// Detaching video layers on expand/restore can leave players the user never paused in the paused
    /// state. The system pause may land after restore, so the grid re-checks a few times and resumes them.
    func testSystemPausedTilesResumeAfterRestore() async throws {
        let host = ReceiverHost(legacyPairingForTests: true)
        defer { host.revoke() }
        try await liveGrid(host)
        let tiles = host.multiview.tiles
        host.execute(.expandView(try XCTUnwrap(tiles.last).id))
        host.execute(.restoreGrid)
        XCTAssertTrue(host.multiview.hasPendingResumeChecks)
        tiles[1].player.pause()
        tiles[3].player.pause()
        await wait(seconds: 30) { host.multiview.statuses().allSatisfy { $0.phase == "Playing" } }
        XCTAssertEqual(host.multiview.statuses().map(\.phase), Array(repeating: "Playing", count: 4))
    }
    func testUserPauseStaysPausedAcrossExpandAndRestore() async throws {
        let host = ReceiverHost(legacyPairingForTests: true)
        defer { host.revoke() }
        try await liveGrid(host)
        host.execute(.pause)
        XCTAssertTrue(host.multiview.isUserPaused)
        XCTAssertFalse(host.multiview.hasPendingResumeChecks)
        let tiles = host.multiview.tiles
        host.execute(.expandView(try XCTUnwrap(tiles.last).id))
        host.execute(.restoreGrid)
        try await Task.sleep(for: .seconds(1.5))
        XCTAssertTrue(tiles.allSatisfy { $0.player.timeControlStatus == .paused }, "A user pause must survive expand/restore")
        host.execute(.play)
        XCTAssertFalse(host.multiview.isUserPaused)
        await wait(seconds: 30) { host.multiview.statuses().allSatisfy { $0.phase == "Playing" } }
        XCTAssertEqual(host.multiview.statuses().map(\.phase), Array(repeating: "Playing", count: 4))
    }
    func testPrimaryPausedBeforeMultiviewStaysPausedAndNewTileFollows() async throws {
        let host = ReceiverHost(legacyPairingForTests: true)
        defer { host.revoke() }
        let run = UUID().uuidString
        let urls = try (0..<2).map { try XCTUnwrap(URL(string: "http://127.0.0.1:8765/media/live.m3u8?run=\(run)&tile=\($0)")) }
        host.execute(.load(urls[0], title: "Live 1"))
        await wait { host.status().phase == "Playing" }
        host.execute(.pause) // Not in Multiview yet, so this pauses the player directly.
        XCTAssertEqual(host.player.timeControlStatus, .paused)
        host.execute(.addView(urls[1], title: "Live 2"))
        host.multiview.resumeChecks = [.milliseconds(200), .milliseconds(400)]
        XCTAssertTrue(host.multiview.isUserPaused, "The primary's pause is the user's intent")
        let tiles = host.multiview.tiles
        XCTAssertEqual(tiles.count, 2)
        host.execute(.expandView(tiles[1].id))
        host.execute(.restoreGrid)
        try await Task.sleep(for: .seconds(1.5))
        XCTAssertTrue(tiles.allSatisfy { $0.player.timeControlStatus == .paused }, "Primary and the added tile must stay paused")
        host.execute(.play)
        await wait(seconds: 30) { host.multiview.statuses().allSatisfy { $0.phase == "Playing" } }
        XCTAssertEqual(host.multiview.statuses().map(\.phase), ["Playing", "Playing"])
    }
    func testTileAddedWhileUserPausedIsPausedAndStaysPaused() async throws {
        let host = ReceiverHost(legacyPairingForTests: true)
        defer { host.revoke() }
        try await liveGrid(host, count: 2)
        host.execute(.pause)
        host.execute(.addView(try XCTUnwrap(URL(string: "http://127.0.0.1:8765/media/live.m3u8?added=\(UUID().uuidString)")), title: "Added"))
        let tiles = host.multiview.tiles
        XCTAssertEqual(tiles.count, 3)
        XCTAssertTrue(host.multiview.isUserPaused)
        host.execute(.expandView(tiles[2].id))
        host.execute(.restoreGrid)
        try await Task.sleep(for: .seconds(1.5))
        XCTAssertTrue(tiles.allSatisfy { $0.player.timeControlStatus == .paused })
        host.execute(.play)
        await wait(seconds: 30) { host.multiview.statuses().allSatisfy { $0.phase == "Playing" } }
        XCTAssertEqual(host.multiview.statuses().map(\.phase), Array(repeating: "Playing", count: 3))
    }
    func testResumeChecksFinishAndStopBeingPending() async throws {
        let host = ReceiverHost(legacyPairingForTests: true)
        defer { host.revoke() }
        try await liveGrid(host)
        host.execute(.expandView(try XCTUnwrap(host.multiview.tiles.last).id))
        XCTAssertTrue(host.multiview.hasPendingResumeChecks)
        await wait(seconds: 10) { !host.multiview.hasPendingResumeChecks }
        XCTAssertFalse(host.multiview.hasPendingResumeChecks)
    }
    func testExitCancelsPendingResumeChecks() async throws {
        let host = ReceiverHost(legacyPairingForTests: true)
        defer { host.revoke() }
        try await liveGrid(host)
        host.execute(.expandView(try XCTUnwrap(host.multiview.tiles.last).id))
        XCTAssertTrue(host.multiview.hasPendingResumeChecks)
        host.execute(.exitMultiview)
        XCTAssertFalse(host.multiview.hasPendingResumeChecks)
        XCTAssertTrue(host.multiview.tiles.isEmpty)
    }
    /// The video changes views when the grid closes, and tvOS can pause it without anyone asking.
    func testVideoPausedByTheSystemWhileTheGridClosesKeepsPlaying() async throws {
        let host = ReceiverHost(legacyPairingForTests: true)
        defer { host.revoke() }
        try await liveGrid(host, count: 2)
        host.execute(.exitMultiview)
        host.player.pause()
        XCTAssertEqual(host.status().phase, "Paused")
        await wait(seconds: 30) { host.status().phase == "Playing" }
        XCTAssertEqual(host.status().phase, "Playing")
    }
    func testPauseChosenByTheUserSurvivesLeavingTheGrid() async throws {
        let host = ReceiverHost(legacyPairingForTests: true)
        defer { host.revoke() }
        try await liveGrid(host, count: 2)
        host.execute(.pause)
        host.execute(.exitMultiview)
        try await Task.sleep(for: .seconds(1.5))
        XCTAssertEqual(host.status().phase, "Paused", "A pause in the grid must survive leaving it")
    }
    func testPauseRightAfterLeavingTheGridIsKept() async throws {
        let host = ReceiverHost(legacyPairingForTests: true)
        defer { host.revoke() }
        try await liveGrid(host, count: 2)
        host.execute(.exitMultiview)
        host.execute(.pause)
        try await Task.sleep(for: .seconds(1.5))
        XCTAssertEqual(host.status().phase, "Paused", "A pause from the phone must stop the automatic resume")
    }
    func testPauseWithTheTVRemoteIsKeptOnceTheVideoPlaysAgain() async throws {
        let host = ReceiverHost(legacyPairingForTests: true)
        defer { host.revoke() }
        try await liveGrid(host, count: 2)
        // The second check comes after the pause below, so only a finished resume leaves it alone.
        host.multiview.resumeChecks = [.milliseconds(300), .seconds(4)]
        host.execute(.exitMultiview)
        host.player.pause()
        await wait(seconds: 30) { host.status().phase == "Playing" }
        try await Task.sleep(for: .seconds(1))
        XCTAssertEqual(host.status().phase, "Playing")
        host.player.pause()
        try await Task.sleep(for: .seconds(6))
        XCTAssertEqual(host.status().phase, "Paused", "A pause with the TV remote must not be undone")
    }
    func testLeavingTheGridTwiceKeepsAPause() async throws {
        let host = ReceiverHost(legacyPairingForTests: true)
        defer { host.revoke() }
        try await liveGrid(host, count: 2)
        host.execute(.pause)
        host.execute(.exitMultiview)
        host.execute(.exitMultiview)
        try await Task.sleep(for: .seconds(1.5))
        XCTAssertEqual(host.status().phase, "Paused", "A repeated exit must not restart a paused video")
    }
    func testSlowFirstPlaylistRecoversInEveryTile() async throws {
        let host = ReceiverHost(legacyPairingForTests: true)
        defer { host.revoke() }
        let run = UUID().uuidString
        let urls = try (0..<2).map { try XCTUnwrap(URL(string: "http://127.0.0.1:8765/media/slow-live.m3u8?run=\(run)&tile=\($0)")) }
        host.execute(.load(urls[0], title: "Main"))
        host.execute(.addView(urls[1], title: "Second"))
        // Only some OS versions stall here; testStalledLoadsAreReloaded checks the reload itself everywhere.
        await wait { host.multiview.statuses().map(\.phase) == ["Playing", "Playing"] }
        XCTAssertEqual(host.multiview.statuses().map(\.phase), ["Playing", "Playing"])
    }
    func testStalledLoadsAreReloadedInTheGridAndAfterLeavingIt() async throws {
        let host = ReceiverHost(legacyPairingForTests: true)
        defer { host.revoke() }
        let urls = try (0..<2).map { try XCTUnwrap(URL(string: "http://127.0.0.1:8765/media/never.m3u8?tile=\($0)")) }
        host.execute(.load(urls[0], title: "Main"))
        host.execute(.addView(urls[1], title: "Second"))
        let players = host.multiview.tiles.map(\.player)
        let items = players.map(\.currentItem)
        XCTAssertEqual(players.count, 2)
        await wait { zip(players, items).allSatisfy { $0.currentItem !== $1 } }
        for (player, item) in zip(players, items) { XCTAssertFalse(player.currentItem === item, "A stalled load must be reloaded") }

        // The tile owns recovery after a retry, so leaving the grid must hand it back to the queue.
        host.execute(.retryView(try XCTUnwrap(host.multiview.tiles.first).id))
        host.execute(.exitMultiview)
        let retried = try XCTUnwrap(host.player.currentItem)
        await wait { host.player.currentItem !== retried }
        XCTAssertFalse(host.player.currentItem === retried, "Recovery must survive leaving the grid")
        XCTAssertNotNil(host.player.currentItem)

        host.execute(.stop)
        XCTAssertNil(host.player.currentItem)
    }
    /// The livestream fixture plays its first segments and then requests a segment that never
    /// arrives, leaving AVPlayer ready but waiting forever. The tile must reload it on its own.
    func testTileStuckBufferingAfterPlaybackStartsIsReloaded() async throws {
        let host = ReceiverHost(legacyPairingForTests: true)
        defer { host.revoke() }
        let run = UUID().uuidString
        let live = try XCTUnwrap(URL(string: "http://127.0.0.1:8765/media/live.m3u8?run=\(run)&tile=0"))
        let stall = try XCTUnwrap(URL(string: "http://127.0.0.1:8765/media/stall-live.m3u8?run=\(run)"))
        host.execute(.load(live, title: "Live"))
        host.execute(.addView(stall, title: "Stall"))
        let tile = try XCTUnwrap(host.multiview.tiles.last)
        let item = try XCTUnwrap(tile.player.currentItem)
        await wait(seconds: 30) { tile.player.currentTime().seconds > 0.5 }
        XCTAssertGreaterThan(tile.player.currentTime().seconds, 0.5, "Fixture must play before it stalls")
        await wait(seconds: 30) { ReceiverPlaybackStatus.observe(tile.player).phase == "Buffering" }
        XCTAssertEqual(ReceiverPlaybackStatus.observe(tile.player).phase, "Buffering")
        let stalledItem = try XCTUnwrap(tile.player.currentItem)
        await wait(seconds: 45) { tile.player.currentItem !== stalledItem }
        XCTAssertFalse(tile.player.currentItem === stalledItem, "A tile stuck buffering after playback started must be reloaded")
        XCTAssertFalse(tile.player.currentItem === item)
        XCTAssertNotNil(tile.player.currentItem)
    }

    func testBufferingReloadsAreBoundedWithoutProgress() async throws {
        let url = try XCTUnwrap(URL(string: "http://127.0.0.1:8765/media/stall-live.m3u8?run=\(UUID().uuidString)"))
        let player = AVPlayer(url: url)
        let recovery = StalledLoadRecovery()
        defer { recovery.cancel(); player.replaceCurrentItem(with: nil) }
        player.play()
        await wait(seconds: 30) { ReceiverPlaybackStatus.observe(player).phase == "Buffering" }
        XCTAssertEqual(ReceiverPlaybackStatus.observe(player).phase, "Buffering")
        let item = player.currentItem
        var reloads = 0
        // Leaving the stuck item in place proves consecutive attempts are bounded without progress.
        recovery.watch(player, after: [.seconds(30)], stallAfter: .milliseconds(400), pollInterval: .milliseconds(100)) { reloads += 1 }
        await wait(seconds: 5) { reloads == 2 }
        XCTAssertEqual(reloads, 2, "Buffering recovery must stop after a few consecutive attempts")
        try await Task.sleep(for: .seconds(1))
        XCTAssertEqual(reloads, 2, "Attempts without progress must stay bounded")
        XCTAssertTrue(player.currentItem === item)
    }

    func testUserPausedTilesAreNotReloadedAndResume() async throws {
        let host = ReceiverHost(legacyPairingForTests: true)
        defer { host.revoke() }
        try await liveGrid(host)
        let tiles = host.multiview.tiles
        let items = tiles.map(\.player.currentItem)
        host.execute(.pause)
        try await Task.sleep(for: .seconds(12))
        for (tile, item) in zip(tiles, items) {
            XCTAssertTrue(tile.player.currentItem === item, "\(tile.title) was reloaded while the user had paused it")
            XCTAssertEqual(tile.player.timeControlStatus, .paused)
        }
        host.execute(.play)
        await wait(seconds: 30) { host.multiview.statuses().allSatisfy { $0.phase == "Playing" } }
        XCTAssertEqual(host.multiview.statuses().map(\.phase), Array(repeating: "Playing", count: 4))
        for (tile, item) in zip(tiles, items) {
            XCTAssertTrue(tile.player.currentItem === item, "\(tile.title) was reloaded while paused or on resume")
        }
    }

    private func wait(seconds: TimeInterval = 120, until condition: () -> Bool) async {
        let deadline = Date().addingTimeInterval(seconds)
        while !condition(), Date() < deadline { try? await Task.sleep(for: .milliseconds(100)) }
    }
    func testFailedTileDoesNotStopOtherStreamsAndRetryIsLocal() async throws {
        let host = ReceiverHost(legacyPairingForTests: true)
        defer { host.revoke() }
        host.execute(.load(try source("healthy"), title: "Healthy"))
        let healthy = try XCTUnwrap(host.player.currentItem)
        host.execute(.addView(try XCTUnwrap(URL(string: "http://127.0.0.1:8765/expired.mp4")), title: "Expired"))
        let failed = try XCTUnwrap(host.multiview.tiles.last)
        for _ in 0..<100 {
            if failed.player.currentItem?.status == .failed && host.player.currentTime().seconds > 0.2 { break }
            try await Task.sleep(for: .milliseconds(100))
        }
        XCTAssertEqual(host.status().tiles?.last?.phase, "Failed")
        XCTAssertGreaterThan(host.player.currentTime().seconds, 0.2)
        let failedItem = failed.player.currentItem
        host.execute(.retryView(failed.id))
        XCTAssertFalse(failed.player.currentItem === failedItem)
        XCTAssertTrue(host.player.currentItem === healthy)
        host.execute(.load(try source("replacement"), title: "Replacement"))
        XCTAssertTrue(host.multiview.tiles.isEmpty)
        XCTAssertNil(failed.player.currentItem)
        XCTAssertEqual(host.status().currentTitle, "Replacement")
    }
    func testQueueAdvancesOnExitAfterPrimaryEndedDuringMultiview() async throws {
        let host = ReceiverHost(legacyPairingForTests: true)
        host.observeEnd()
        defer { host.revoke() }
        host.execute(.load(try source("short"), title: "First"))
        host.execute(.enqueue(try source("next"), title: "Next"))
        host.execute(.addView(try source("other"), title: "Other"))
        for _ in 0..<120 {
            if ReceiverPlaybackStatus.observe(host.player).phase == "Ended" { break }
            try await Task.sleep(for: .milliseconds(100))
        }
        XCTAssertEqual(ReceiverPlaybackStatus.observe(host.player).phase, "Ended")
        XCTAssertEqual(host.status().currentTitle, "First")
        host.execute(.exitMultiview)
        XCTAssertEqual(host.status().currentTitle, "Next")
    }

    func testVideoAddedDuringMultiviewPlaysOnExitWhenTheFirstHadAlreadyEnded() async throws {
        let host = ReceiverHost(legacyPairingForTests: true)
        host.observeEnd()
        defer { host.revoke() }
        host.execute(.load(try source("ended-first"), title: "First"))
        await wait(seconds: 60) { ReceiverPlaybackStatus.observe(host.player).phase == "Ended" }
        XCTAssertEqual(ReceiverPlaybackStatus.observe(host.player).phase, "Ended")
        host.execute(.addView(try source("other-view"), title: "Other"))
        host.execute(.enqueue(try source("added-in-grid"), title: "Next"))
        XCTAssertEqual(host.status().currentTitle, "First", "The queue waits while the grid is open")
        await wait(seconds: 30) { ReceiverPlaybackStatus.observe(host.player).phase == "Ended" }
        host.execute(.exitMultiview)
        XCTAssertEqual(host.status().currentTitle, "Next")
    }

    func testExpiryPreservesTilesAndRevokeReleasesEveryPlayer() throws {
        let host = ReceiverHost(legacyPairingForTests: true)
        host.start()
        defer { host.revoke() }
        host.execute(.load(try source("one"), title: "One"))
        host.execute(.addView(try source("two"), title: "Two"))
        let tiles = host.multiview.tiles
        host.expirePairingCode()
        XCTAssertEqual(host.multiview.tiles.map(\.id), tiles.map(\.id))
        XCTAssertTrue(tiles.allSatisfy { $0.player.currentItem != nil })
        host.revoke()
        XCTAssertTrue(host.multiview.tiles.isEmpty)
        XCTAssertTrue(tiles.allSatisfy { $0.player.currentItem == nil })
    }

    private func session(_ host: ReceiverHost, _ command: ReceiverCommand, as controller: ControllerID, takeover: Bool = false) -> SessionResponse? {
        host.executeSessionCommand(
            command, controllerID: controller,
            metadata: SessionCommandMetadata(sessionID: host.sessionAuthority.sessionID, expectedRevision: nil, operationID: OperationID(), takeover: takeover)
        )
    }

    func testOwnerDisconnectRemovesPrivateTilesAndLeavesMultiview() throws {
        let host = ReceiverHost(legacyPairingForTests: true)
        defer { host.revoke() }
        let owner = ControllerID("owner")
        _ = session(host, .load(try source("priv-main"), title: "Secret main", isPrivate: true), as: owner)
        _ = session(host, .addView(try source("priv-tile"), title: "Secret tile", isPrivate: true), as: owner)
        XCTAssertTrue(host.multiview.isActive)
        XCTAssertEqual(host.status(viewer: ControllerID("stranger")).tiles?.map(\.title), ["Private source", "Private source"])
        XCTAssertEqual(host.status(viewer: ControllerID("stranger")).currentTitle, "Private source")
        XCTAssertEqual(host.status(viewer: owner).tiles?.map(\.title), ["Secret main", "Secret tile"])

        host.controllerDisconnected(owner)
        XCTAssertFalse(host.multiview.isActive)
        XCTAssertEqual(host.status().queueCount, 0)
        XCTAssertNil(host.status().tiles)
    }

    func testNonOwnerDisconnectKeepsOwnersPrivateContent() throws {
        let host = ReceiverHost(legacyPairingForTests: true)
        defer { host.revoke() }
        let owner = ControllerID("owner")
        _ = session(host, .load(try source("priv-main"), title: "Secret main", isPrivate: true), as: owner)
        _ = session(host, .addView(try source("priv-tile"), title: "Secret tile", isPrivate: true), as: owner)
        host.controllerDisconnected(ControllerID("bystander"))
        XCTAssertEqual(host.multiview.tiles.count, 2)
        XCTAssertEqual(host.status().queueCount, 1)
        XCTAssertEqual(host.sessionAuthority.activeControllerID, owner)
    }

    func testTakeoverRemovesPreviousOwnersPrivateTilesButKeepsPublicOnes() throws {
        let host = ReceiverHost(legacyPairingForTests: true)
        defer { host.revoke() }
        let owner = ControllerID("owner")
        _ = session(host, .load(try source("pub-main"), title: "Public main"), as: owner)
        _ = session(host, .addView(try source("priv-tile"), title: "Secret tile", isPrivate: true), as: owner)
        XCTAssertEqual(host.multiview.tiles.count, 2)
        _ = session(host, .status, as: ControllerID("new"), takeover: true)
        XCTAssertFalse(host.multiview.isActive, "Only the public queue tile remains, so Multiview exits")
        XCTAssertEqual(host.status().queueCount, 1)
    }

    func testMultiviewQueueNavigationEnforcesOwnershipAndAcknowledges() throws {
        let host = ReceiverHost(legacyPairingForTests: true)
        defer { host.revoke() }
        let owner = ControllerID("owner")
        _ = session(host, .load(try source("main"), title: "Main"), as: owner)
        _ = session(host, .addView(try source("tile"), title: "Tile"), as: owner)
        let intruder = try XCTUnwrap(session(host, .next, as: ControllerID("other")))
        if case .rejected(.controllerConflict) = intruder.outcome {} else { XCTFail("Non-owner must be rejected, got \(intruder.outcome)") }
        let ack = try XCTUnwrap(session(host, .removeCurrent, as: owner))
        XCTAssertEqual(ack.outcome, .applied)
        XCTAssertNotNil(ack.acknowledgedOperationID)
        XCTAssertEqual(host.status().queueCount, 1, "Queue navigation is deferred while Multiview is active")
        XCTAssertEqual(session(host, .enqueue(try source("second"), title: "Second"), as: owner)?.outcome, .applied)
        let current = try XCTUnwrap(host.sessionAuthority.currentItemID)
        let second = try XCTUnwrap(host.sessionAuthority.itemID(at: 1))
        let revision = host.sessionAuthority.revision
        let playing = try XCTUnwrap(host.player.currentItem)
        for command in [ReceiverCommand.playItem(second), .removeItem(current), .selectSubtitle(nil, itemID: current)] {
            XCTAssertEqual(session(host, command, as: owner)?.outcome, .applied)
            XCTAssertEqual(host.sessionAuthority.revision, revision, "\(command) must wait until Multiview ends")
            XCTAssertEqual(host.sessionAuthority.currentItemID, current)
            XCTAssertTrue(host.player.currentItem === playing)
            if case .rejected(.controllerConflict) = session(host, command, as: ControllerID("other"))?.outcome {} else {
                XCTFail("Non-owner must be rejected for \(command)")
            }
        }
        XCTAssertEqual(host.status().queueCount, 2)
    }

    func testLegacyExecuteIsInertOutsideLegacyPairing() throws {
        let host = ReceiverHost()
        defer { host.revoke() }
        host.execute(.load(try source("main"), title: "Main"))
        XCTAssertEqual(host.status().queueCount, 0)
    }

    /// The on-screen Exit and end-of-item advance run on production hosts, which are not in legacy mode.
    func testOnScreenExitAndPublicMultiviewWorkOutsideLegacyPairing() throws {
        let host = ReceiverHost()
        defer { host.revoke() }
        let owner = ControllerID("owner")
        _ = session(host, .load(try source("pub-main"), title: "Public main"), as: owner)
        _ = session(host, .addView(try source("pub-tile"), title: "Public tile"), as: owner)
        XCTAssertTrue(host.multiview.isActive)
        host.executeLocal(.exitMultiview)
        XCTAssertFalse(host.multiview.isActive)
        XCTAssertNil(host.status().tiles)
    }

    func testCycleAudioWrapsAroundTiles() throws {
        let playback = MultiviewPlayback()
        defer { playback.exit(preservingQueuePlayer: false) }

        playback.cycleAudio()
        XCTAssertNil(playback.audioFocusID)

        let first = MultiviewTile(url: try source("cycle-1"), title: "One")
        playback.add(url: try source("cycle-2"), title: "Two", primary: first)
        playback.add(url: try source("cycle-3"), title: "Three", primary: first)
        XCTAssertEqual(playback.tiles.count, 3)
        XCTAssertEqual(playback.audioFocusID, playback.tiles[0].id)

        playback.cycleAudio()
        XCTAssertEqual(playback.audioFocusID, playback.tiles[1].id)
        XCTAssertFalse(playback.tiles[1].player.isMuted)
        XCTAssertTrue(playback.tiles[0].player.isMuted)

        playback.cycleAudio()
        XCTAssertEqual(playback.audioFocusID, playback.tiles[2].id)

        playback.cycleAudio()
        XCTAssertEqual(playback.audioFocusID, playback.tiles[0].id)
    }

    func testCycleExpandedWrapsForwardAndBackwardAndIgnoresGridMode() throws {
        let playback = MultiviewPlayback()
        defer { playback.exit(preservingQueuePlayer: false) }

        playback.cycleExpanded()
        XCTAssertNil(playback.expandedTileID)
        XCTAssertNil(playback.expandedTile)

        let first = MultiviewTile(url: try source("expand-1"), title: "One")
        playback.add(url: try source("expand-2"), title: "Two", primary: first)
        playback.add(url: try source("expand-3"), title: "Three", primary: first)
        XCTAssertEqual(playback.tiles.count, 3)
        XCTAssertEqual(playback.audioFocusTile?.id, playback.tiles[0].id)
        XCTAssertEqual(playback.tileIndex(of: playback.tiles[2].id), 2)

        // Calling cycleExpanded in grid mode leaves expandedTileID nil.
        playback.cycleExpanded()
        XCTAssertNil(playback.expandedTileID)

        playback.expand(playback.tiles[0].id)
        XCTAssertEqual(playback.expandedTile?.id, playback.tiles[0].id)

        playback.cycleExpanded()
        XCTAssertEqual(playback.expandedTileID, playback.tiles[1].id)
        XCTAssertTrue(playback.hasPendingResumeChecks)

        playback.cycleExpanded()
        XCTAssertEqual(playback.expandedTileID, playback.tiles[2].id)

        playback.cycleExpanded()
        XCTAssertEqual(playback.expandedTileID, playback.tiles[0].id)

        playback.cycleExpanded(forward: false)
        XCTAssertEqual(playback.expandedTileID, playback.tiles[2].id)

        playback.togglePlayPause()
        XCTAssertTrue(playback.isUserPaused)
        playback.togglePlayPause()
        XCTAssertFalse(playback.isUserPaused)

        // Idempotent focusAudio keeps target unmuted without muting/unmuting churn,
        // and restoreGrid when already in grid mode does not schedule redundant resume checks.
        let focused = playback.tiles[0]
        playback.focusAudio(focused.id)
        XCTAssertFalse(focused.player.isMuted)
        playback.focusAudio(focused.id)
        XCTAssertFalse(focused.player.isMuted)
        XCTAssertTrue(playback.tiles[1].player.isMuted)

        playback.restoreGrid()
        XCTAssertNil(playback.expandedTileID)
        playback.pause()
        XCTAssertFalse(playback.hasPendingResumeChecks)
        playback.restoreGrid()
        XCTAssertFalse(playback.hasPendingResumeChecks)
    }

    func testInactiveExitEmitsNoObservationInvalidationsAndPrivateTileIDsTracksPrivateStreams() throws {
        let playback = MultiviewPlayback()
        defer { playback.exit(preservingQueuePlayer: false) }

        let flag = ObservationFlag()
        withObservationTracking {
            _ = playback.tiles.count
            _ = playback.audioFocusID
            _ = playback.expandedTileID
            _ = playback.notice
            _ = playback.isUserPaused
        } onChange: {
            flag.mark()
        }

        playback.exit(preservingQueuePlayer: false)
        XCTAssertFalse(flag.isTriggered, "Inactive multiview exit must not trigger redundant @Observable invalidations")
        XCTAssertTrue(playback.privateTileIDs.isEmpty)

        playback.add(url: try source("pub-1"), title: "Public 1", isPrivate: false, primary: nil)
        XCTAssertTrue(playback.privateTileIDs.isEmpty)
        playback.add(url: try source("priv-1"), title: "Private 1", isPrivate: true, primary: nil)
        XCTAssertEqual(playback.privateTileIDs, Set([playback.tiles[1].id]))

        playback.exit(preservingQueuePlayer: false)
        XCTAssertTrue(playback.tiles.isEmpty)
        XCTAssertTrue(playback.privateTileIDs.isEmpty)
    }
}
