import AVFoundation
import CastCore
import XCTest
@testable import OpenScreen

/// These need no fixture server: the clips come from the app bundle.
@MainActor final class DemoSetupTests: XCTestCase {
    func testEveryClipIsBundledAndPlayable() async throws {
        for clip in DemoMedia.Clip.allCases {
            let url = DemoMedia.playbackURL(for: clip.url)
            XCTAssertTrue(url.isFileURL, clip.rawValue)
            let asset = AVURLAsset(url: url)
            let (isPlayable, duration) = try await asset.load(.isPlayable, .duration)
            XCTAssertTrue(isPlayable, clip.rawValue)
            XCTAssertGreaterThan(duration.seconds, 30, clip.rawValue)
        }
    }

    func testSamplePlaysInTheLocalPlayer() async throws {
        let playback = PlaybackController()
        defer { playback.stop() }
        let source = try DemoMedia.Clip.aurora.candidate()
        playback.play(source)
        XCTAssertEqual((playback.player.currentItem?.asset as? AVURLAsset)?.url.isFileURL, true)
        try await waitUntil { playback.player.currentTime().seconds > 0.2 }
        XCTAssertNil(playback.message)
        XCTAssertEqual(playback.queue.current, source)
    }

    func testSimulatedTVPlaysOnlyAfterApproval() async throws {
        let tv = SimulatedReceiver(discoveryDelay: .zero)
        defer { tv.stop() }
        let clip = DemoMedia.Clip.fractal
        tv.search()
        XCTAssertEqual(tv.phase, .searching)
        tv.connect()
        XCTAssertEqual(tv.phase, .searching, "A TV cannot be selected before it is found")
        try await waitUntil { tv.phase == .found }
        tv.approve()
        XCTAssertEqual(tv.phase, .found, "Approval needs a request")
        tv.connect()
        tv.send(.load(clip.url, title: clip.title))
        XCTAssertNil(tv.player.currentItem, "Commands before approval must be ignored")
        tv.decline()
        XCTAssertEqual(tv.phase, .found)
        tv.connect()
        tv.approve()
        XCTAssertEqual(tv.phase, .connected)
        XCTAssertNotEqual(tv.idleScreenMessage, "Ready to connect", "A connected TV must not ask to be connected")
        tv.send(.load(clip.url, title: clip.title))
        try await waitUntil { tv.status.phase == "Playing" && tv.status.position > 0.2 }
        XCTAssertEqual(tv.status.currentTitle, clip.title)
        XCTAssertEqual(tv.status.queueCount, 1)
    }

    func testSimulatedTVControls() async throws {
        let tv = SimulatedReceiver(discoveryDelay: .zero)
        defer { tv.stop() }
        let clip = DemoMedia.Clip.cells
        tv.search()
        try await waitUntil { tv.phase == .found }
        tv.connect()
        tv.approve()
        tv.send(.load(clip.url, title: clip.title))
        try await waitUntil { tv.status.phase == "Playing" }
        tv.send(.pause)
        try await waitUntil { tv.status.phase == "Paused" }
        tv.send(.seek(30))
        try await waitUntil { tv.status.position >= 29 }
        tv.send(.play)
        try await waitUntil { tv.status.phase == "Playing" }
        tv.send(.stop)
        XCTAssertEqual(tv.status.phase, "Idle")
        XCTAssertNil(tv.currentTitle)
        XCTAssertEqual(tv.phase, .connected)
        tv.send(.load(clip.url, title: clip.title))
        tv.disconnect()
        XCTAssertEqual(tv.phase, .found)
        XCTAssertNil(tv.player.currentItem)
    }

    func testSimulatedTVQueueCommandsAdvanceAndRemoveCleanly() async throws {
        let tv = SimulatedReceiver(discoveryDelay: .zero)
        defer { tv.stop() }
        let first = DemoMedia.Clip.aurora
        let second = DemoMedia.Clip.fractal
        tv.search()
        try await waitUntil { tv.phase == .found }
        tv.connect()
        tv.approve()

        tv.send(.enqueue(first.url, title: first.title))
        tv.send(.enqueue(first.url, title: first.title)) // Duplicate ignored.
        tv.send(.enqueue(second.url, title: second.title))
        try await waitUntil { tv.status.phase == "Playing" }
        XCTAssertEqual(tv.status.currentTitle, first.title)
        XCTAssertEqual(tv.status.queueCount, 2)

        tv.send(.next)
        try await waitUntil { tv.status.currentTitle == second.title && tv.status.phase == "Playing" }
        XCTAssertEqual(tv.status.queueCount, 1)

        tv.send(.removeCurrent)
        XCTAssertEqual(tv.status.phase, "Idle")
        XCTAssertEqual(tv.status.queueCount, 0)
        XCTAssertNil(tv.currentTitle)
    }

    private func waitUntil(_ condition: () -> Bool) async throws {
        for _ in 0..<300 {
            if condition() { return }
            try await Task.sleep(for: .milliseconds(100))
        }
        XCTFail("Demo playback did not reach the expected state")
        throw NSError(domain: "DemoSetupTimeout", code: 1)
    }
}
