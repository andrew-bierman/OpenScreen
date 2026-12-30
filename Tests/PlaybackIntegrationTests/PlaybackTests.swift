import XCTest
import AVKit
import CastCore
@testable import OpenScreen

@MainActor final class PlaybackTests: XCTestCase {
    func testQueueDeduplicatesAndStopClearsIt() throws {
        let model = PlaybackController()
        let a = try MediaCandidate(url: XCTUnwrap(URL(string: "https://example.org/a.mp4")), pageURL: XCTUnwrap(URL(string: "https://example.org")), title: "A")
        model.enqueue(a); model.enqueue(a)
        XCTAssertEqual(model.queue.items.count, 1)
        model.stop()
        XCTAssertTrue(model.queue.items.isEmpty)
    }
    func testPrivateQueueIsDiscardedOnBackground() throws {
        let model = PlaybackController()
        let source = try MediaCandidate(url: XCTUnwrap(URL(string: "https://example.org/a.mp4?secret=x")), pageURL: XCTUnwrap(URL(string: "https://example.org")), title: "Private", isPrivate: true)
        model.enqueue(source); model.closePrivatePlayback()
        XCTAssertTrue(model.queue.items.isEmpty)
    }
    func testUnsupportedFormatIsRejectedWithoutReplacingTheQueue() throws {
        let model = PlaybackController()
        let page = try XCTUnwrap(URL(string: "https://example.org"))
        let queued = try MediaCandidate(url: XCTUnwrap(URL(string: "https://example.org/a.mp4")), pageURL: page, title: "Queued")
        model.enqueue(queued)
        model.play(try MediaCandidate(url: XCTUnwrap(URL(string: "https://example.org/a.mpd")), pageURL: page, title: "DASH"))
        XCTAssertEqual(model.message?.contains("not supported"), true)
        XCTAssertEqual(model.queue.items, [queued])
        XCTAssertNil(model.player.currentItem)
    }
    func testCoverSitsAboveAFullScreenPlayerAndOnlyWhileItIsNeeded() async throws {
        let scene = try XCTUnwrap(UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }.first)
        let window = UIWindow(windowScene: scene)
        window.rootViewController = UIViewController()
        window.isHidden = false
        defer { window.isHidden = true }
        let player = AVPlayerViewController()
        player.modalPresentationStyle = .fullScreen
        window.rootViewController?.present(player, animated: false)
        for _ in 0..<50 where player.viewIfLoaded?.window == nil { try await Task.sleep(for: .milliseconds(100)) }
        let playerWindow = try XCTUnwrap(player.viewIfLoaded?.window)

        var isPrivate = false
        let cover = PrivatePlaybackCover()
        cover.start { isPrivate }
        let before = scene.windows
        let center = NotificationCenter.default
        center.post(name: UIScene.willDeactivateNotification, object: scene)
        XCTAssertEqual(scene.windows.filter { !before.contains($0) }, [], "Normal playback is never covered")

        isPrivate = true
        center.post(name: UIScene.willDeactivateNotification, object: scene)
        let added = scene.windows.filter { !before.contains($0) && !$0.isHidden }
        XCTAssertEqual(added.count, 1)
        let coverWindow = try XCTUnwrap(added.first)
        XCTAssertGreaterThan(coverWindow.windowLevel.rawValue, playerWindow.windowLevel.rawValue)
        XCTAssertEqual(coverWindow.frame, playerWindow.frame)

        center.post(name: UIScene.didActivateNotification, object: scene)
        XCTAssertTrue(coverWindow.isHidden)
    }
    func testBlockedSubtitleTrackClearsSelectionAndSurfacesError() async throws {
        let model = PlaybackController()
        defer { model.stop() }
        let page = try XCTUnwrap(URL(string: "https://example.org"))
        let unsafeSubURL = try XCTUnwrap(URL(string: "http://127.0.0.1/blocked.vtt"))
        let track = try SubtitleTrack(url: unsafeSubURL, language: "en", label: "English", format: .vtt)
        let source = try MediaCandidate(
            url: XCTUnwrap(URL(string: "https://example.org/video.mp4")),
            pageURL: page,
            title: "Video",
            subtitles: [track]
        )
        model.play(source)
        for _ in 0..<50 {
            if model.subtitleError != nil { break }
            try await Task.sleep(for: .milliseconds(50))
        }
        XCTAssertNil(model.selectedSubtitleID)
        XCTAssertNotNil(model.subtitleError)

        model.selectSubtitle(nil)
        XCTAssertNil(model.subtitleError)
    }

    func testUpdateActiveSubtitleResolvesAndClearsWithoutChurn() {
        let model = PlaybackController()
        defer { model.stop() }
        model.updateActiveSubtitle(at: 5.0)
        XCTAssertNil(model.activeSubtitleText)

        model.subtitleCues = [
            SubtitleCue(startSeconds: 1.0, endSeconds: 3.0, text: "First"),
            SubtitleCue(startSeconds: 5.0, endSeconds: 7.0, text: "Second")
        ]
        model.updateActiveSubtitle(at: 2.0)
        XCTAssertEqual(model.activeSubtitleText, "First")
        model.updateActiveSubtitle(at: 2.5)
        XCTAssertEqual(model.activeSubtitleText, "First")
        model.updateActiveSubtitle(at: 4.0)
        XCTAssertNil(model.activeSubtitleText)
        model.updateActiveSubtitle(at: 6.0)
        XCTAssertEqual(model.activeSubtitleText, "Second")
        model.stepSubtitleSync(by: 4) // +1.0s shift: cue [1...3] now displays at [2...4]
        model.updateActiveSubtitle(at: 3.5)
        XCTAssertEqual(model.activeSubtitleText, "First")
        model.resetSubtitleSync()
        model.clearSubtitles()
        XCTAssertNil(model.activeSubtitleText)
        XCTAssertTrue(model.activeSubtitleSpans.isEmpty)
    }

    func testChaptersQueuePersistenceAndPiPHandoffLiveWiring() throws {
        let suiteName = "app.openscreen.tests.queue-persistence.\(UUID().uuidString)"
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suiteName))
        defer { defaults.removePersistentDomain(forName: suiteName) }

        let store = PlaybackQueueStore(defaults: defaults)
        let model = PlaybackController(queueStore: store)
        defer { model.stop() }

        // 1. Live WebVTT chapter loading + O(log N) updates without churn.
        model.loadChapters(from: """
        WEBVTT

        00:00:00.000 --> 00:00:30.000
        Intro

        00:00:30.000 --> 00:01:00.000
        Act I
        """)
        XCTAssertEqual(model.chapters.count, 2)
        model.updateActiveChapter(at: 10)
        XCTAssertEqual(model.activeChapter?.title, "Intro")
        model.updateActiveChapter(at: 45)
        XCTAssertEqual(model.activeChapter?.title, "Act I")

        // 2. Queue persistence excludes private & expired items across controller launches.
        let page = try XCTUnwrap(URL(string: "https://example.org"))
        let publicSource = try MediaCandidate(
            url: XCTUnwrap(URL(string: "https://cdn.example.org/public.mp4")),
            pageURL: page,
            title: "Public Video"
        )
        let privateSource = try MediaCandidate(
            url: XCTUnwrap(URL(string: "https://cdn.example.org/private.mp4")),
            pageURL: page,
            title: "Private Video",
            isPrivate: true
        )
        model.enqueue(publicSource)
        model.enqueue(privateSource)

        let relaunched = PlaybackController(queueStore: PlaybackQueueStore(defaults: defaults))
        defer { relaunched.stop() }
        XCTAssertEqual(relaunched.queue.items.map(\.title), ["Public Video"])

        // 3. PiP state machine enforces TV handoff pause + private cover dismissal.
        let startEffects = model.handlePiPEvent(.requestStart(isPrivate: false, isCastingToReceiver: false, wasPlaying: true))
        XCTAssertEqual(startEffects, [.startSystemPiP])
        _ = model.handlePiPEvent(.didStart)
        let handoffEffects = model.handlePiPEvent(.beginReceiverHandoff)
        XCTAssertEqual(handoffEffects, [.pauseLocalAudio, .stopSystemPiP])
        XCTAssertEqual(model.pipState.phase, .handingOffToReceiver)
    }
}

@MainActor final class MediaFixturePlaybackTests: XCTestCase {
    func testProgressiveAndHLSDecodeAndSeek() async throws {
        for path in ["sample.mp4", "master.m3u8"] {
            let url = try XCTUnwrap(URL(string: "http://127.0.0.1:8765/media/\(path)"))
            let item = AVPlayerItem(url: url)
            let player = AVPlayer(playerItem: item)
            for _ in 0..<250 {
                if item.status != .unknown { break }
                try await Task.sleep(for: .milliseconds(100))
            }
            XCTAssertEqual(item.status, .readyToPlay, "Fixture should decode: \(path)")
            guard item.status == .readyToPlay else { continue }
            XCTAssertGreaterThan(item.duration.seconds, 7)
            let sought = await player.seek(to: CMTime(seconds: 3, preferredTimescale: 600), toleranceBefore: .zero, toleranceAfter: .zero)
            XCTAssertTrue(sought)
            player.play()
            await wait { player.currentTime().seconds > 3 }
            XCTAssertGreaterThan(player.currentTime().seconds, 3, "Playback should advance after seeking: \(path)")
            player.pause()
        }
    }
    func testExpiredAndBrokenSourcesFailWithoutAdvancingQueue() async throws {
        for path in ["expired.mp4", "broken.mp4"] {
            let model = PlaybackController()
            let source = try MediaCandidate(url: XCTUnwrap(URL(string: "http://127.0.0.1:8765/\(path)")), pageURL: XCTUnwrap(URL(string: "http://127.0.0.1:8765")), title: path)
            model.play(source)
            for _ in 0..<250 {
                if model.message != nil { break }
                try await Task.sleep(for: .milliseconds(100))
            }
            XCTAssertNotNil(model.message)
            XCTAssertEqual(model.queue.current, source)
            XCTAssertEqual(model.queue.items.count, 1)
            model.stop()
        }
    }
    private func fixture(_ path: String, isPrivate: Bool = false) throws -> MediaCandidate {
        try MediaCandidate(url: XCTUnwrap(URL(string: "http://127.0.0.1:8765/\(path)")), pageURL: XCTUnwrap(URL(string: "http://127.0.0.1:8765")), title: path, isPrivate: isPrivate)
    }
    func testSkipAfterFailurePlaysNextAndSkippingTheLastStops() async throws {
        let model = PlaybackController()
        defer { model.stop() }
        let broken = try fixture("broken.mp4")
        let next = try fixture("media/long.m3u8")
        model.play(broken); model.enqueue(next)
        await wait { model.message != nil }
        XCTAssertNotNil(model.message)
        XCTAssertEqual(model.queue.items, [broken, next])

        model.skip()
        XCTAssertEqual(model.queue.items, [next])
        XCTAssertNil(model.message, "The skipped source's failure must not be shown for the next one")
        await wait { model.queue.phase == .playing }
        XCTAssertEqual(model.queue.phase, .playing)
        XCTAssertNil(model.message)

        model.skip()
        XCTAssertTrue(model.queue.items.isEmpty)
        XCTAssertEqual(model.queue.phase, .idle)
        XCTAssertNil(model.player.currentItem)
    }
    func testStopAfterFailureClearsTheWarning() async throws {
        let model = PlaybackController()
        model.play(try fixture("broken.mp4"))
        await wait { model.message != nil }
        XCTAssertNotNil(model.message)
        model.stop()
        XCTAssertNil(model.message, "A later queue must not show the stopped video's warning")
    }
    func testRemovingQueuedItemsOnlyReloadsWhenTheCurrentOneIsRemoved() throws {
        let model = PlaybackController()
        defer { model.stop() }
        let current = try fixture("media/long.m3u8")
        let publicNext = try fixture("media/sample.mp4")
        let removed = try fixture("media/sample.mp4?removed=1")
        let privateNext = try fixture("media/sample.mp4?private=1", isPrivate: true)
        model.play(current)
        for source in [removed, privateNext, publicNext] { model.enqueue(source) }
        let playing = try XCTUnwrap(model.player.currentItem)

        model.remove(id: removed.id)
        model.closePrivatePlayback()
        XCTAssertEqual(model.queue.items, [current, publicNext])
        XCTAssertTrue(model.player.currentItem === playing, "Removing later items must not restart the current video")

        model.remove(id: current.id)
        XCTAssertEqual(model.queue.items, [publicNext])
        XCTAssertEqual((model.player.currentItem?.asset as? AVURLAsset)?.url, publicNext.url)
    }
    func testRediscoveredSourceReplacesExpiredItemAndKeepsQueue() async throws {
        let model = PlaybackController()
        defer { model.stop() }
        let page = try XCTUnwrap(URL(string: "http://127.0.0.1:8765/signed"))
        func signed(_ lifetime: TimeInterval, page: URL) throws -> MediaCandidate {
            let exp = Int(Date().addingTimeInterval(lifetime).timeIntervalSince1970)
            return try MediaCandidate(url: XCTUnwrap(URL(string: "http://127.0.0.1:8765/media/expiring-long.m3u8?exp=\(exp)")), pageURL: page, title: "Signed")
        }
        let expired = try signed(-60, page: page)
        let renewed = try signed(3600, page: page)
        let next = try MediaCandidate(url: XCTUnwrap(URL(string: "http://127.0.0.1:8765/media/sample.mp4")), pageURL: page, title: "Next")
        model.play(expired); model.enqueue(next)
        await wait { model.message != nil }
        XCTAssertEqual(model.message?.contains("link has expired"), true)
        XCTAssertEqual(model.queue.items, [expired, next])

        XCTAssertEqual(model.beginRediscovery(), expired)
        model.play(renewed)
        XCTAssertEqual(model.queue.items, [renewed, next])
        XCTAssertNil(model.message)
        await wait { model.queue.phase == .playing }
        XCTAssertEqual(model.queue.phase, .playing)

        // Only a source from the same page takes over the item's place.
        XCTAssertEqual(model.beginRediscovery(), renewed)
        let other = try signed(3600, page: XCTUnwrap(URL(string: "http://127.0.0.1:8765/other")))
        model.play(other)
        XCTAssertEqual(model.queue.items, [other])
    }
    func testSlowFirstLivePlaylistStillPlays() async throws {
        let model = PlaybackController()
        defer { model.stop() }
        let url = try XCTUnwrap(URL(string: "http://127.0.0.1:8765/media/slow-live.m3u8?run=\(UUID().uuidString)"))
        model.play(try MediaCandidate(url: url, pageURL: XCTUnwrap(URL(string: "http://127.0.0.1:8765")), title: "Live"))
        await wait { model.player.timeControlStatus == .playing }
        XCTAssertEqual(model.player.timeControlStatus, .playing)
        XCTAssertNil(model.message)
    }
    func testStalledLoadIsReloadedWithoutLosingTheQueue() async throws {
        let model = PlaybackController()
        defer { model.stop() }
        let source = try MediaCandidate(url: XCTUnwrap(URL(string: "http://127.0.0.1:8765/media/never.m3u8")), pageURL: XCTUnwrap(URL(string: "http://127.0.0.1:8765")), title: "Stalled")
        model.play(source)
        let item = try XCTUnwrap(model.player.currentItem)
        await wait { model.player.currentItem !== item }
        XCTAssertNotNil(model.player.currentItem)
        XCTAssertFalse(model.player.currentItem === item, "A stalled load must be reloaded")
        XCTAssertEqual(model.queue.current, source)
        XCTAssertNil(model.message)
    }
    func testStalledLoadRecoveryIsBoundedKeepsPauseAndStopsWithItsItem() async throws {
        let url = try XCTUnwrap(URL(string: "http://127.0.0.1:8765/media/never.m3u8"))
        let delays: [Duration] = [.milliseconds(200), .milliseconds(200)]
        let player = AVPlayer(playerItem: AVPlayerItem(url: url))
        let recovery = StalledLoadRecovery()
        var reloads = 0
        let reload: @MainActor () -> Void = {
            reloads += 1; player.replaceCurrentItem(with: AVPlayerItem(url: url)); player.play()
        }
        recovery.watch(player, after: delays, reload: reload)
        await wait { reloads == 2 }
        try await Task.sleep(for: .seconds(1))
        XCTAssertEqual(reloads, 2, "Attempts must be bounded")
        XCTAssertEqual(player.timeControlStatus, .paused, "Reloading must not resume a paused player")

        player.play()
        recovery.watch(player, after: delays, reload: reload)
        await wait { reloads == 4 }
        XCTAssertNotEqual(player.timeControlStatus, .paused, "Reloading must not pause a playing player")

        recovery.watch(player, after: delays, reload: reload)
        player.replaceCurrentItem(with: AVPlayerItem(url: url))
        try await Task.sleep(for: .seconds(1))
        XCTAssertEqual(reloads, 4, "A different item must not be reloaded")

        recovery.watch(player, after: delays, reload: reload)
        recovery.cancel()
        try await Task.sleep(for: .seconds(1))
        XCTAssertEqual(reloads, 4, "Cancelling must stop recovery")
        XCTAssertEqual(player.currentItem?.status, .unknown, "The fixture must still be loading")
        player.replaceCurrentItem(with: nil)
    }
    private func wait(seconds: TimeInterval = 120, until condition: () -> Bool) async {
        let deadline = Date().addingTimeInterval(seconds)
        while !condition(), Date() < deadline { try? await Task.sleep(for: .milliseconds(100)) }
    }
    func testNaturalEndAdvancesQueueExactlyOnce() async throws {
        let model = PlaybackController()
        let page = try XCTUnwrap(URL(string: "http://127.0.0.1:8765"))
        let first = try MediaCandidate(url: XCTUnwrap(URL(string: "http://127.0.0.1:8765/media/sample.mp4")), pageURL: page, title: "First")
        let next = try MediaCandidate(url: XCTUnwrap(URL(string: "http://127.0.0.1:8765/redirect")), pageURL: page, title: "Second")
        model.play(first); model.enqueue(next)
        for _ in 0..<300 {
            if model.queue.current == next { break }
            try await Task.sleep(for: .milliseconds(100))
        }
        XCTAssertEqual(model.queue.current, next)
        XCTAssertEqual(model.queue.items.count, 1)
        model.stop()
    }
    func testMidPlayReloadResumesFromStallPosition() async throws {
        let model = PlaybackController(stallAfter: .milliseconds(500))
        defer { model.stop() }
        let page = try XCTUnwrap(URL(string: "http://127.0.0.1:8765"))
        let url = try XCTUnwrap(URL(string: "http://127.0.0.1:8765/media/stall-vod.m3u8?run=\(UUID().uuidString)"))
        let source = try MediaCandidate(url: url, pageURL: page, title: "Stall VOD", kind: .hls)
        model.play(source)
        let firstItem = try XCTUnwrap(model.player.currentItem)
        await wait { model.player.currentTime().seconds >= 3.5 }
        XCTAssertGreaterThanOrEqual(model.player.currentTime().seconds, 3.5, "Fixture must play before it stalls")
        await wait { model.player.currentItem !== firstItem }
        XCTAssertFalse(model.player.currentItem === firstItem, "A VOD that stalls mid-playback must reload")
        let replacement = try XCTUnwrap(model.player.currentItem)
        await wait { replacement.status == .readyToPlay }
        XCTAssertEqual(replacement.status, .readyToPlay)
        try await Task.sleep(for: .seconds(2))
        XCTAssertGreaterThanOrEqual(
            model.player.currentTime().seconds, 3.0,
            "Reloading after a mid-play stall must resume near the stall position, not restart at 0"
        )
    }
    func testHLSVariantLoadingAndQualitySwitchingPreservesPositionAndState() async throws {
        let model = PlaybackController()
        defer { model.stop() }
        let page = try XCTUnwrap(URL(string: "http://127.0.0.1:8765"))
        let masterURL = try XCTUnwrap(URL(string: "http://127.0.0.1:8765/media/master.m3u8"))
        let source = try MediaCandidate(url: masterURL, pageURL: page, title: "Master HLS", kind: .hls)
        model.play(source)

        await wait { !model.orderedVariants.isEmpty && model.player.currentItem?.status == .readyToPlay }
        XCTAssertEqual(model.orderedVariants.count, 1)
        let variant = try XCTUnwrap(model.orderedVariants.first)
        XCTAssertEqual(variant.height, 180)
        XCTAssertEqual(model.qualityPreference, .auto)

        let sought = await model.player.seek(to: CMTime(seconds: 3, preferredTimescale: 600), toleranceBefore: .zero, toleranceAfter: .zero)
        XCTAssertTrue(sought)
        model.player.pause()

        model.selectQuality(.exact(variantID: variant.id))
        XCTAssertEqual(model.qualityPreference, .exact(variantID: variant.id))
        await wait {
            (model.player.currentItem?.asset as? AVURLAsset)?.url == variant.url
                && model.player.currentItem?.status == .readyToPlay
                && model.player.currentTime().seconds >= 2.0
                && model.queue.phase != .loading
        }
        XCTAssertEqual((model.player.currentItem?.asset as? AVURLAsset)?.url, variant.url)
        XCTAssertEqual(model.player.timeControlStatus, .paused, "Paused state should be preserved across quality switch")
        XCTAssertEqual(model.queue.phase, .paused, "Queue phase should stay paused across quality switch while paused")
        XCTAssertGreaterThanOrEqual(model.player.currentTime().seconds, 2.0)

        model.player.play()
        await wait { model.player.timeControlStatus == .playing }
        model.selectQuality(.auto)
        XCTAssertEqual(model.qualityPreference, .auto)
        await wait {
            (model.player.currentItem?.asset as? AVURLAsset)?.url == masterURL
                && model.player.currentItem?.status == .readyToPlay
                && model.player.currentTime().seconds >= 2.0
                && model.player.timeControlStatus != .paused
                && model.queue.phase != .loading
        }
        XCTAssertEqual((model.player.currentItem?.asset as? AVURLAsset)?.url, masterURL)
        XCTAssertNotEqual(model.player.timeControlStatus, .paused, "Playing state should be preserved across quality switch")
        XCTAssertEqual(model.queue.phase, .playing, "Queue phase should stay playing across quality switch while playing")
        XCTAssertGreaterThanOrEqual(model.player.currentTime().seconds, 2.0)

        model.stop()
        XCTAssertTrue(model.orderedVariants.isEmpty)
        XCTAssertEqual(model.qualityPreference, .auto)
    }
    func testLiveStreamWindowAndJumpToLive() async throws {
        let model = PlaybackController()
        defer { model.stop() }
        let page = try XCTUnwrap(URL(string: "http://127.0.0.1:8765"))
        let liveURL = try XCTUnwrap(URL(string: "http://127.0.0.1:8765/media/live.m3u8?run=\(UUID().uuidString)"))
        let source = try MediaCandidate(url: liveURL, pageURL: page, title: "Live", kind: .hls)
        model.play(source)

        await wait {
            model.isLiveStream
                && model.liveSeekWindow?.supportsDVR == true
                && model.player.timeControlStatus == .playing
        }
        XCTAssertTrue(model.isLiveStream)
        let window = try XCTUnwrap(model.liveSeekWindow)
        XCTAssertTrue(window.supportsDVR)

        let behindTarget = CMTime(seconds: window.start, preferredTimescale: 600)
        let soughtBehind = await model.player.seek(to: behindTarget, toleranceBefore: .zero, toleranceAfter: .zero)
        XCTAssertTrue(soughtBehind)
        await wait { !model.isAtLiveEdge }
        XCTAssertFalse(model.isAtLiveEdge)

        model.jumpToLive()
        await wait { model.isAtLiveEdge }
        XCTAssertTrue(model.isAtLiveEdge)

        model.stop()
        XCTAssertFalse(model.isLiveStream)
        XCTAssertNil(model.liveSeekWindow)
        XCTAssertTrue(model.isAtLiveEdge)
    }

    func testPlaybackRateAndSkipControls() async throws {
        let model = PlaybackController()
        defer { model.stop() }
        let page = try XCTUnwrap(URL(string: "http://127.0.0.1:8765"))
        let vodURL = try XCTUnwrap(URL(string: "http://127.0.0.1:8765/media/sample.mp4?run=\(UUID().uuidString)"))
        let source = try MediaCandidate(url: vodURL, pageURL: page, title: "Sample", kind: .progressive)
        model.play(source)

        await wait { model.queue.phase == .playing && model.player.timeControlStatus == .playing }

        model.setPlaybackRate(1.5)
        XCTAssertEqual(model.playbackRate, 1.5)
        XCTAssertEqual(model.player.rate, 1.5, accuracy: 0.01)

        model.setPlaybackRate(99.0)
        XCTAssertEqual(model.playbackRate, 1.0)

        model.skip(by: -30)
        await wait { model.player.currentTime().seconds < 1.0 }
        XCTAssertGreaterThanOrEqual(model.player.currentTime().seconds, 0)

        // Rapid consecutive skips accumulate from the pending seek target instead of collapsing onto one delta.
        model.player.pause()
        _ = await model.player.seek(to: .zero, toleranceBefore: .zero, toleranceAfter: .zero)
        model.skip(by: 2)
        model.skip(by: 2)
        await wait { model.player.currentTime().seconds >= 3.5 }
        XCTAssertGreaterThanOrEqual(model.player.currentTime().seconds, 3.5)

        // Non-finite skip delta is ignored cleanly.
        let beforeInvalid = model.player.currentTime().seconds
        model.skip(by: .nan)
        XCTAssertEqual(model.player.currentTime().seconds, beforeInvalid, accuracy: 0.5)

        model.stop()
        XCTAssertEqual(model.playbackRate, 1.0)
    }
}
