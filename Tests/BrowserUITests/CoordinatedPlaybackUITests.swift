import XCTest

@MainActor
final class CoordinatedPlaybackUITests: XCTestCase {
    func testNearbyTVPlaybackAndControls() throws {
        guard ProcessInfo.processInfo.environment["OPENSCREEN_EXTERNAL_PHONE_TEST"] == "1" else {
            throw XCTSkip("Requires an explicitly coordinated simulator receiver test.")
        }
        continueAfterFailure = false
        let app = XCUIApplication()
        app.launchArguments = ["--fixture-url", "http://127.0.0.1:8765/dynamic"]
        app.launch()

        let media = app.buttons.matching(NSPredicate(format: "label BEGINSWITH 'Media:'")).firstMatch
        XCTAssertTrue(media.waitForExistence(timeout: 30))
        let discovered = XCTNSPredicateExpectation(predicate: NSPredicate(format: "label != 'Media: 0'"), object: media)
        XCTAssertEqual(XCTWaiter.wait(for: [discovered], timeout: 45), .completed)
        // iOS 26 bottom-bar toolbar items can report an invalid XCTest activation point even when visible.
        media.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.5)).tap()
        if !app.navigationBars["Detected Media"].waitForExistence(timeout: 10) {
            media.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.5)).tap()
            XCTAssertTrue(app.navigationBars["Detected Media"].waitForExistence(timeout: 10))
        }
        let play = app.buttons["Play"].firstMatch
        XCTAssertTrue(play.waitForExistence(timeout: 10))
        play.tap()
        let receiver = app.buttons["OpenScreen TV receiver"]
        XCTAssertTrue(receiver.waitForExistence(timeout: 10), "Playback destination picker did not appear")
        receiver.tap()
        XCTAssertTrue(app.navigationBars["Native Apple TV"].waitForExistence(timeout: 10),
                      "Playback destination picker did not hand off to the TV controls")
        let destination = app.buttons["OpenScreen TV"]
        XCTAssertTrue(app.staticTexts["Nearby TVs"].waitForExistence(timeout: 10))
        XCTAssertTrue(destination.waitForExistence(timeout: 45), "Bonjour did not discover the running TV simulator")
        attach(app, "Nearby TVs discovery")
        destination.tap()

        let queue = app.staticTexts["0 items in TV queue"]
        XCTAssertTrue(queue.waitForExistence(timeout: 35), "TV approval did not produce an authenticated empty queue")
        let status = app.staticTexts["receiverStatus"]
        let idle = try waitForStatus(status, "No autoplay") { $0.phase == "Idle" && $0.item == "-" && $0.milliseconds == 0 }
        XCTAssertEqual(idle.phase, "Idle")
        attach(app, "Approved without autoplay")

        app.buttons["Play selected source (replace TV queue)"].tap()
        let playing = try waitForStatus(status, "Explicit play") { $0.phase == "Playing" && $0.item != "-" && $0.milliseconds > 0 }
        _ = try waitForStatus(status, "Advancing playback") {
            $0.phase == "Playing" && $0.item == playing.item && $0.milliseconds >= playing.milliseconds + 250
        }
        attach(app, "Explicit play")
        app.buttons["Pause"].tap()
        let paused = try waitForStatus(status, "Pause") { $0.phase == "Paused" && $0.item == playing.item }
        RunLoop.current.run(until: Date().addingTimeInterval(1.25))
        let stillPaused = try XCTUnwrap(readStatus(status))
        XCTAssertEqual(stillPaused.phase, "Paused")
        XCTAssertEqual(stillPaused.item, paused.item)
        XCTAssertEqual(stillPaused.milliseconds, paused.milliseconds, accuracy: 150)
        attach(app, "Paused")

        app.buttons["Play"].tap()
        _ = try waitForStatus(status, "Resume") {
            $0.phase == "Playing" && $0.item == paused.item && $0.milliseconds >= paused.milliseconds + 250
        }
        attach(app, "Resumed")
        app.terminate()
    }

    private struct PlaybackStatus {
        let phase: String
        let milliseconds: Double
        let item: String
    }

    private func readStatus(_ element: XCUIElement) -> PlaybackStatus? {
        guard let value = element.value as? String else { return nil }
        let fields = value.split(separator: " ")
        guard fields.count == 3, let milliseconds = Double(fields[1]) else { return nil }
        return PlaybackStatus(phase: String(fields[0]), milliseconds: milliseconds, item: String(fields[2]))
    }

    private func waitForStatus(_ element: XCUIElement, _ stage: String,
                               matching: (PlaybackStatus) -> Bool) throws -> PlaybackStatus {
        let deadline = Date().addingTimeInterval(10)
        repeat {
            if let status = readStatus(element), matching(status) { return status }
            RunLoop.current.run(until: Date().addingTimeInterval(0.15))
        } while Date() < deadline
        throw PlaybackStatusTimeout(stage: stage, value: element.value as? String)
    }

    private struct PlaybackStatusTimeout: LocalizedError {
        let stage: String
        let value: String?
        var errorDescription: String? { "\(stage) did not reach expected TV status (last value: \(value ?? "none"))" }
    }

    private func attach(_ app: XCUIApplication, _ name: String) {
        let screenshot = XCTAttachment(screenshot: app.screenshot())
        screenshot.name = name
        screenshot.lifetime = .keepAlways
        add(screenshot)
    }
}
