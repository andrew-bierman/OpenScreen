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
            for _ in 0..<100 {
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
            for _ in 0..<100 {
                if model.message != nil { break }
                try await Task.sleep(for: .milliseconds(100))
            }
            XCTAssertNotNil(model.message)
            XCTAssertEqual(model.queue.current, source)
            XCTAssertEqual(model.queue.items.count, 1)
            model.stop()
        }
    }
    func testNaturalEndAdvancesQueueExactlyOnce() async throws {
        let model = PlaybackController()
        let page = try XCTUnwrap(URL(string: "http://127.0.0.1:8765"))
        let first = try MediaCandidate(url: XCTUnwrap(URL(string: "http://127.0.0.1:8765/media/sample.mp4")), pageURL: page, title: "First")
        let next = try MediaCandidate(url: XCTUnwrap(URL(string: "http://127.0.0.1:8765/redirect")), pageURL: page, title: "Second")
        model.play(first); model.enqueue(next)
        for _ in 0..<150 {
            if model.queue.current == next { break }
            try await Task.sleep(for: .milliseconds(100))
        }
        XCTAssertEqual(model.queue.current, next)
        XCTAssertEqual(model.queue.items.count, 1)
        model.stop()
    }
}
