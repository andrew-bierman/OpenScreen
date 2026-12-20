import XCTest
import AVFoundation
import CastCore
@testable import OpenScreen

@MainActor final class PlaybackTests: XCTestCase {
    func testQueueRetainsSourceUntilExplicitSkip() throws {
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
            try await Task.sleep(for: .seconds(1))
            XCTAssertGreaterThan(player.currentTime().seconds, 3)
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
}
