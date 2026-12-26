import AVFoundation
import CastCore
import XCTest
@testable import OpenScreenTV

/// These need no phone or fixture server: the clips come from the app bundle.
@MainActor final class DemoPlaybackTests: XCTestCase {
    func testSamplePlaysRestartsAndExitsWithoutAPhone() async throws {
        let host = ReceiverHost()
        defer { host.revoke() }
        XCTAssertFalse(host.isPlayingDemo)
        host.playDemo()
        XCTAssertTrue(host.isPlayingDemo)
        XCTAssertNil(host.sessionAuthority.activeControllerID, "The demo must not block a real phone")
        try await waitUntil { host.status().phase == "Playing" && host.status().position > 0.2 }
        host.executeLocal(.pause)
        try await waitUntil { host.status().phase == "Paused" }
        host.executeLocal(.retryCurrent)
        try await waitUntil { host.status().phase == "Playing" }
        host.executeLocal(.stop)
        XCTAssertFalse(host.isPlayingDemo)
        XCTAssertFalse(host.hasMedia)
    }

    func testMultiviewDemoPlaysEveryClipAndExitsToReady() async throws {
        let host = ReceiverHost()
        defer { host.revoke() }
        host.playMultiviewDemo()
        XCTAssertEqual(host.multiview.tiles.map(\.url), DemoMedia.Clip.allCases.map(\.url))
        XCTAssertEqual(host.multiview.tiles.count, MultiviewPlayback.limit)
        XCTAssertFalse(host.isPlayingDemo, "Multiview shows its own controls")
        XCTAssertEqual(host.multiview.statuses().filter(\.hasAudio).count, 1)
        try await waitUntil { host.multiview.statuses().allSatisfy { $0.phase == "Playing" } }
        host.executeLocal(.exitMultiview)
        XCTAssertFalse(host.multiview.isActive)
        XCTAssertFalse(host.hasMedia)
    }

    func testAPhoneCanReplaceTheDemo() throws {
        let host = ReceiverHost()
        defer { host.revoke() }
        host.playDemo()
        let phone = ControllerID("phone")
        // Reserved loopback discard port, as in ReceiverHostTests.
        let url = try XCTUnwrap(URL(string: "http://127.0.0.1:9/video.mp4"))
        host.executeSessionCommand(.load(url, title: "Phone video"), controllerID: phone, metadata: nil)
        XCTAssertEqual(host.sessionAuthority.activeControllerID, phone)
        XCTAssertFalse(host.isPlayingDemo)
        XCTAssertTrue(host.hasMedia)
    }

    private func waitUntil(_ condition: () -> Bool) async throws {
        for _ in 0..<300 {
            if condition() { return }
            try await Task.sleep(for: .milliseconds(100))
        }
        XCTFail("TV demo did not reach the expected state")
        throw NSError(domain: "DemoPlaybackTimeout", code: 1)
    }
}
