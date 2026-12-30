import XCTest
import CastCore
import GoogleCastDynamic
@testable import OpenScreen

@MainActor
final class GoogleCastTests: XCTestCase {
    private func candidate(kind: MediaKind = .hls, isPrivate: Bool = false) throws -> MediaCandidate {
        try MediaCandidate(
            url: XCTUnwrap(URL(string: "https://media.example.org/video.m3u8?token=exact%2Fsignature&quality=720")),
            pageURL: XCTUnwrap(URL(string: "https://page.example.org/private-account?secret=never-export")),
            title: "Account secret never-export", kind: kind, isPrivate: isPrivate
        )
    }

    func testSDKMediaPreservesSignedURLWithoutExportingBrowserMetadata() throws {
        let source = try candidate()
        let media = try GoogleCastMedia.information(for: source)
        XCTAssertEqual(media.contentURL?.absoluteString, source.url.absoluteString)
        XCTAssertEqual(media.contentType, "application/x-mpegURL")
        XCTAssertEqual(media.streamType, .unknown)
        XCTAssertEqual(media.metadata?.string(forKey: kGCKMetadataKeyTitle), "OpenScreen video")
        XCTAssertNil(media.customData)
        XCTAssertNil(media.entity)
        XCTAssertNil(media.metadata?.string(forKey: kGCKMetadataKeySubtitle))
    }

    func testProgressiveMediaUsesBufferedMP4() throws {
        let media = try GoogleCastMedia.information(for: candidate(kind: .progressive))
        XCTAssertEqual(media.contentType, "video/mp4")
        XCTAssertEqual(media.streamType, .buffered)
    }

    func testPrivateAndUnsupportedSourcesAreRejectedBeforeSDKLoad() throws {
        XCTAssertThrowsError(try GoogleCastMedia.information(for: candidate(isPrivate: true)))
        XCTAssertThrowsError(try GoogleCastMedia.information(for: candidate(kind: .dash)))
        XCTAssertThrowsError(try GoogleCastMedia.information(for: candidate(kind: .unknown)))
    }

    func testSDKOptionsDisableAnalyticsAndDeferDiscovery() {
        let options = GoogleCastRuntime.makeOptions()
        XCTAssertTrue(options.disableAnalyticsLogging)
        XCTAssertTrue(options.startDiscoveryAfterFirstTapOnCastButton)
        XCTAssertTrue(options.suspendSessionsWhenBackgrounded)
        XCTAssertEqual(kGCKDefaultMediaReceiverApplicationID, "CC1AD845")
        let services = Bundle.main.object(forInfoDictionaryKey: "NSBonjourServices") as? [String] ?? []
        XCTAssertTrue(services.contains("_googlecast._tcp"))
        XCTAssertTrue(services.contains("_CC1AD845._googlecast._tcp"))
    }

    func testRuntimeDisablesSDKLoggingAndUsesSDKExpandedControls() {
        GoogleCastRuntime.configure()
        let logger = GCKLogger.sharedInstance()
        XCTAssertFalse(logger.loggingEnabled)
        XCTAssertFalse(logger.fileLoggingEnabled)
        XCTAssertFalse(logger.consoleLoggingEnabled)
        XCTAssertTrue(GCKCastContext.sharedInstance().useDefaultExpandedMediaControls)
    }

    func testDisconnectedControlsDoNotCreateSessionsOrLoadPendingMedia() throws {
        let controller = GoogleCastController()
        controller.load(try candidate())
        XCTAssertFalse(controller.connected)
        XCTAssertEqual(controller.message, "Connect to a Google Cast device first.")
        controller.play()
        controller.pause()
        controller.stop()
        controller.next()
        controller.enqueue(try candidate())
        XCTAssertEqual(controller.phase, .disconnected)
        XCTAssertEqual(controller.queueCount, 0)
        controller.load(try candidate(isPrivate: true))
        XCTAssertEqual(controller.message, "Private browsing sources cannot be sent through Google Cast.")
        controller.disconnect()
    }

    func testDisconnectedSeekAndSkipDoNotCreateSessionsOrMutateState() {
        let controller = GoogleCastController()
        XCTAssertNil(controller.deviceName)
        XCTAssertNil(controller.currentTitle)
        XCTAssertEqual(controller.streamPosition, 0)
        XCTAssertEqual(controller.streamDuration, 0)

        controller.previous()
        XCTAssertEqual(controller.message, "Connect to a Google Cast device first.")

        controller.togglePlayPause()
        XCTAssertEqual(controller.message, "Connect to a Google Cast device first.")

        controller.seek(to: 30)
        XCTAssertFalse(controller.connected)
        XCTAssertEqual(controller.phase, .disconnected)
        XCTAssertEqual(controller.message, "Connect to a Google Cast device first.")

        controller.skip(by: 15)
        XCTAssertEqual(controller.message, "Connect to a Google Cast device first.")

        controller.skip(by: -15)
        XCTAssertEqual(controller.message, "Connect to a Google Cast device first.")

        // Non-finite inputs are ignored without changing state.
        let controller2 = GoogleCastController()
        controller2.seek(to: .nan)
        XCTAssertNil(controller2.message)
        controller2.skip(by: .infinity)
        XCTAssertNil(controller2.message)
    }

    func testNextSkipTargetAccumulatesRapidSkipsAndClampsWithinDuration() {
        let now = Date(timeIntervalSince1970: 1_000)
        let first = GoogleCastController.nextSkipTarget(
            currentPosition: 30,
            pendingTarget: nil,
            pendingDeadline: nil,
            delta: 15,
            duration: 120,
            now: now
        )
        XCTAssertEqual(first, 45)

        // Rapid second tap before deadline builds on pendingTarget even when SDK position still reads 30.
        let second = GoogleCastController.nextSkipTarget(
            currentPosition: 30,
            pendingTarget: first,
            pendingDeadline: now.addingTimeInterval(GoogleCastController.skipAccumulationWindow),
            delta: 15,
            duration: 120,
            now: now.addingTimeInterval(0.4)
        )
        XCTAssertEqual(second, 60)

        // Expired pending target falls back to live SDK position and clamps to duration / 0.
        let expired = GoogleCastController.nextSkipTarget(
            currentPosition: 110,
            pendingTarget: 45,
            pendingDeadline: now.addingTimeInterval(-0.1),
            delta: 15,
            duration: 120,
            now: now
        )
        XCTAssertEqual(expired, 120)

        let clampedLow = GoogleCastController.nextSkipTarget(
            currentPosition: 5,
            pendingTarget: nil,
            pendingDeadline: nil,
            delta: -15,
            duration: 120,
            now: now
        )
        XCTAssertEqual(clampedLow, 0)

        XCTAssertNil(GoogleCastController.nextSkipTarget(
            currentPosition: 10,
            pendingTarget: nil,
            pendingDeadline: nil,
            delta: .nan,
            duration: 120,
            now: now
        ))
    }
}
