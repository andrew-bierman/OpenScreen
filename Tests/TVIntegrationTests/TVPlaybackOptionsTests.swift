import XCTest
import AVFoundation
import CastCore
@testable import OpenScreenTV

@MainActor
final class TVPlaybackOptionsTests: XCTestCase {
    private let phone = ControllerID("phone")

    override func setUp() async throws { SubtitleSource.allowsLocalFixtures = true }
    override func tearDown() async throws { SubtitleSource.allowsLocalFixtures = false }

    private func video(_ name: String) throws -> URL {
        try XCTUnwrap(URL(string: "http://127.0.0.1:8765/media/long.m3u8?loops=150&video=\(name)"))
    }

    private func tracks() throws -> [ReceiverSubtitle] {
        try [("en", "English"), ("es", "Spanish")].map { language, label in
            ReceiverSubtitle(url: try XCTUnwrap(URL(string: "http://127.0.0.1:8765/media/captions-\(language).vtt")), language: language, label: label)
        }
    }

    /// Plays "First" and "Second" with two tracks each, then "Third" with none.
    private func hostWithQueue() throws -> ReceiverHost {
        let host = ReceiverHost(legacyPairingForTests: true)
        host.executeSessionCommand(.load(try video("first"), title: "First", subtitles: try tracks()), controllerID: phone, metadata: nil)
        host.executeSessionCommand(.enqueue(try video("second"), title: "Second", subtitles: try tracks()), controllerID: phone, metadata: nil)
        host.executeSessionCommand(.enqueue(try video("third"), title: "Third"), controllerID: phone, metadata: nil)
        return host
    }

    private func wait(for stage: String, seconds: TimeInterval = 60, until condition: () -> Bool) async throws {
        let deadline = Date().addingTimeInterval(seconds)
        while !condition(), Date() < deadline { try await Task.sleep(for: .milliseconds(100)) }
        XCTAssertTrue(condition(), stage)
    }

    func testTrackChosenOnTheTVShowsAndReachesThePhone() async throws {
        let host = try hostWithQueue()
        defer { host.revoke() }
        XCTAssertEqual(host.subtitleChoices, ["English (en)", "Spanish (es)"])
        XCTAssertEqual(host.selectedSubtitleIndex, 0)
        let current = try XCTUnwrap(host.sessionAuthority.currentItemID)
        let revision = host.sessionAuthority.revision

        host.chooseSubtitleOnTV(1, itemID: current)
        XCTAssertEqual(host.selectedSubtitleIndex, 1)
        XCTAssertEqual(host.status(viewer: phone).selectedSubtitle, 1)
        XCTAssertGreaterThan(host.sessionAuthority.revision, revision, "The phone must learn that the session changed")
        XCTAssertEqual(host.sessionAuthority.activeControllerID, phone, "A choice on the TV must not take control from the phone")
        try await wait(for: "The chosen track shows") { host.activeSubtitleText == "Subtítulo de prueba" }

        host.chooseSubtitleOnTV(nil, itemID: current)
        XCTAssertNil(host.selectedSubtitleIndex)
        XCTAssertNil(host.activeSubtitleText)
        XCTAssertNil(host.status(viewer: phone).selectedSubtitle)
        XCTAssertEqual(host.subtitleChoices.count, 2, "Subtitles can be turned on again")
    }

    func testChoiceThatDoesNotFitTheCurrentVideoIsIgnored() throws {
        let host = try hostWithQueue()
        defer { host.revoke() }
        let first = try XCTUnwrap(host.sessionAuthority.currentItemID)
        host.chooseSubtitleOnTV(1, itemID: first)
        let revision = host.sessionAuthority.revision
        for index in [-1, 2, 99] {
            host.chooseSubtitleOnTV(index, itemID: first)
            XCTAssertEqual(host.selectedSubtitleIndex, 1, "Track \(index) does not exist")
            XCTAssertEqual(host.sessionAuthority.revision, revision)
        }

        host.playNextOnTV()
        host.chooseSubtitleOnTV(1, itemID: first)
        XCTAssertEqual(host.selectedSubtitleIndex, 0, "A menu left open for the previous video must not change this one")
    }

    func testPreviousAndNextStepThroughTheQueue() throws {
        let host = try hostWithQueue()
        defer { host.revoke() }
        let first = try XCTUnwrap(host.sessionAuthority.currentItemID)
        host.chooseSubtitleOnTV(1, itemID: first)
        XCTAssertFalse(host.canPlayPrevious)
        XCTAssertTrue(host.canPlayNext)
        let playing = try XCTUnwrap(host.player.currentItem)
        host.playPreviousOnTV()
        XCTAssertTrue(host.player.currentItem === playing, "There is nothing before the first video")

        host.playNextOnTV()
        XCTAssertEqual(host.status(viewer: phone).currentTitle, "Second")
        XCTAssertEqual(host.selectedSubtitleIndex, 0, "A choice belongs to one video")
        XCTAssertTrue(host.canPlayPrevious)
        XCTAssertTrue(host.canPlayNext)

        host.playNextOnTV()
        XCTAssertEqual(host.status(viewer: phone).currentTitle, "Third")
        XCTAssertNil(host.selectedSubtitleIndex)
        XCTAssertEqual(host.subtitleChoices, [])
        XCTAssertTrue(host.canPlayPrevious)
        XCTAssertFalse(host.canPlayNext)
        let last = try XCTUnwrap(host.player.currentItem)
        host.playNextOnTV()
        XCTAssertTrue(host.player.currentItem === last, "There is nothing after the last video")

        host.playPreviousOnTV()
        host.playPreviousOnTV()
        XCTAssertEqual(host.status(viewer: phone).currentID, first)
        XCTAssertEqual(host.selectedSubtitleIndex, 0)
        XCTAssertEqual(host.status(viewer: phone).queueCount, 3, "Going back must not drop videos from the queue")
        XCTAssertEqual(host.sessionAuthority.activeControllerID, phone)
    }

    func testControlsWorkWithoutAPhoneAndDoNotClaimTheSession() throws {
        let host = ReceiverHost(legacyPairingForTests: true)
        defer { host.revoke() }
        host.execute(.load(try video("first"), title: "First", subtitles: try tracks()))
        host.execute(.enqueue(try video("second"), title: "Second"))
        host.chooseSubtitleOnTV(1, itemID: try XCTUnwrap(host.sessionAuthority.currentItemID))
        XCTAssertEqual(host.selectedSubtitleIndex, 1)
        host.playNextOnTV()
        XCTAssertEqual(host.status().currentTitle, "Second")
        XCTAssertNil(host.sessionAuthority.activeControllerID, "A phone must still be able to take control")
    }

    func testChoicesWaitWhileMultiviewIsActive() throws {
        let host = try hostWithQueue()
        defer { host.revoke() }
        host.playNextOnTV()
        let second = try XCTUnwrap(host.sessionAuthority.currentItemID)
        host.executeSessionCommand(.addView(try video("tile"), title: "Tile"), controllerID: phone, metadata: nil)
        XCTAssertTrue(host.multiview.isActive)
        let revision = host.sessionAuthority.revision

        host.chooseSubtitleOnTV(1, itemID: second)
        host.playNextOnTV()
        host.playPreviousOnTV()
        XCTAssertEqual(host.selectedSubtitleIndex, 0)
        XCTAssertEqual(host.sessionAuthority.currentItemID, second)
        XCTAssertEqual(host.sessionAuthority.revision, revision)
    }

    func testControlsAppearOnlyWhenThereIsAChoice() throws {
        let host = ReceiverHost(legacyPairingForTests: true)
        defer { host.revoke() }
        XCTAssertEqual(host.subtitleChoices, [])
        XCTAssertFalse(host.canPlayPrevious)
        XCTAssertFalse(host.canPlayNext)
        XCTAssertFalse(TVPlaybackOptions.isNeeded(for: host))

        host.execute(.load(try video("plain"), title: "Plain"))
        XCTAssertFalse(TVPlaybackOptions.isNeeded(for: host))
        host.execute(.enqueue(try video("added"), title: "Added"))
        XCTAssertTrue(TVPlaybackOptions.isNeeded(for: host))
        host.execute(.load(try video("captioned"), title: "Captioned", subtitles: try tracks()))
        XCTAssertTrue(TVPlaybackOptions.isNeeded(for: host))

        let choices = host.subtitleChoices
        XCTAssertEqual(TVPlaybackOptions.selectedName(host.selectedSubtitleIndex, in: choices), "English (en)")
        XCTAssertEqual(TVPlaybackOptions.selectedName(nil, in: choices), "Off")
        XCTAssertEqual(TVPlaybackOptions.selectedName(2, in: choices), "Off", "A track that is gone must not be read out")
    }
}
