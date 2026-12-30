import AVFoundation
import CastCore
import Observation
import XCTest
@testable import OpenScreen

@MainActor
final class SubtitleSourceAndDiagnosticsTests: XCTestCase {
    override func tearDown() {
        SubtitleSource.clearCache()
        super.tearDown()
    }

    func testSubtitleSourceHonorsDeclaredSignedURLExpiry() throws {
        let now = Date(timeIntervalSince1970: 1_800_000_000)
        let shortExpiry = Int(now.timeIntervalSince1970) + 30
        let url = try XCTUnwrap(URL(string: "https://cdn.example.com/captions.vtt?exp=\(shortExpiry)"))

        SubtitleSource.store("WEBVTT\n\n00:00:00.000 --> 00:00:02.000\nHello", for: url, at: now)

        // Valid before declared expiry
        XCTAssertNotNil(SubtitleSource.cachedText(for: url, now: now.addingTimeInterval(20)))
        // Evicted at/after declared expiry even though default TTL is 300s
        XCTAssertNil(SubtitleSource.cachedText(for: url, now: now.addingTimeInterval(30)))
    }

    func testSubtitleSourceRefusesToCacheAlreadyExpiredSignedURL() throws {
        let now = Date(timeIntervalSince1970: 1_800_000_000)
        let pastExpiry = Int(now.timeIntervalSince1970) - 5
        let url = try XCTUnwrap(URL(string: "https://cdn.example.com/old.vtt?exp=\(pastExpiry)"))

        SubtitleSource.store("WEBVTT\n\n00:00:00.000 --> 00:00:01.000\nStale", for: url, at: now)
        XCTAssertNil(SubtitleSource.cachedText(for: url, now: now))
    }

    func testDiagnosticsMonitorIgnoresUnrelatedPlayerItemStalls() throws {
        let playback = PlaybackController()
        let monitor = PlaybackDiagnosticsMonitor()
        monitor.attach(to: playback)
        defer { monitor.detach() }

        let unrelatedItem = AVPlayerItem(url: try XCTUnwrap(URL(string: "https://example.org/other.mp4")))
        NotificationCenter.default.post(name: .AVPlayerItemPlaybackStalled, object: unrelatedItem)

        XCTAssertTrue(monitor.log.events.isEmpty)
    }

    func testDiagnosticsMonitorGatesNoOpObservableResets() {
        let monitor = PlaybackDiagnosticsMonitor()
        let invalidated = expectation(description: "Observation invalidated")
        invalidated.isInverted = true
        withObservationTracking {
            _ = monitor.observedBitrateBps
            _ = monitor.indicatedBitrateBps
            _ = monitor.sessionStartDate
        } onChange: {
            invalidated.fulfill()
        }

        // Calling syncSource(nil) or clear() when already empty must not emit redundant observation invalidations.
        monitor.syncSource(nil)
        monitor.clear()
        wait(for: [invalidated], timeout: 0)
    }
}
