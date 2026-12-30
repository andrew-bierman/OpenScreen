import XCTest

@MainActor
final class CoordinatedPlaybackUITests: XCTestCase {
    func testNearbyTVPlaybackAndControls() throws {
        guard ProcessInfo.processInfo.environment["OPENSCREEN_EXTERNAL_PHONE_TEST"] == "1" else {
            throw XCTSkip("Requires an explicitly coordinated simulator receiver test.")
        }
        continueAfterFailure = false
        let app = XCUIApplication()
        app.launchArguments = ["--fixture-url", "http://127.0.0.1:8765/remote"]
        app.launch()
        XCTAssertTrue(waitForExistence(app.buttons["Media: 3"], timeout: 120), "The three fixture videos were not discovered")

        let status = app.staticTexts["receiverStatus"]
        openReceiver(video: 1, in: app)
        XCTAssertTrue(app.staticTexts["Nearby TVs"].waitForExistence(timeout: 10))
        connect(app, "Bonjour did not discover the running TV simulator")
        _ = try waitForStatus(status, "Approval without autoplay", timeout: 60) {
            $0.phase == "Idle" && $0.item == "-" && $0.milliseconds == 0
        }
        reveal(app.staticTexts["0 items in TV queue"], in: app)
        attach(app, "Approved without autoplay")

        press(app.buttons["Play selected source (replace TV queue)"], in: app)
        // Cold-loading the first AVPlayer item on a loaded dual-simulator runner can stay in "Loading 0.0" past 10 s.
        let playing = try waitForStatus(status, "Explicit play", timeout: 60) { $0.phase == "Playing" && $0.item != "-" && $0.milliseconds > 0 }
        let first = playing.item
        try waitForProgress(status, "Advancing playback", item: first)
        // Offered in every state, because a video that never finishes loading reports no failure.
        reveal(app.buttons["Retry current source"], in: app)
        press(app.buttons["Pause"], in: app)
        let paused = try waitForStatus(status, "Pause") { $0.phase == "Paused" && $0.item == first }
        RunLoop.current.run(until: Date().addingTimeInterval(1.25))
        let stillPaused = try XCTUnwrap(readStatus(status))
        XCTAssertEqual(stillPaused.phase, "Paused")
        XCTAssertEqual(stillPaused.item, first)
        XCTAssertEqual(stillPaused.milliseconds, paused.milliseconds, accuracy: 150)
        attach(app, "Paused")
        // Skipping while paused, so that playback cannot move the clock.
        let elapsed = app.staticTexts["tvElapsed"]
        reveal(elapsed, in: app)
        let clockBefore = elapsed.label
        press(app.buttons["Forward 30 seconds"], in: app)
        let skipped = try waitForStatus(status, "Skip forward") {
            $0.phase == "Paused" && $0.item == first && $0.milliseconds >= paused.milliseconds + 27_000
        }
        reveal(elapsed, in: app)
        XCTAssertNotEqual(elapsed.label, clockBefore, "The clock did not move")
        attach(app, "Skipped forward")

        // A drag must start on the thumb. The page's videos last 20 minutes.
        let slider = app.sliders["Position"]
        reveal(slider, in: app)
        for attempt in 0..<3 {
            if attempt > 0 { reveal(slider, in: app) }
            // A drag that fell short still moved the thumb, so aim the next one at where it is now.
            let thumb = 0.055 + 0.89 * (readStatus(status)?.milliseconds ?? skipped.milliseconds) / 1_200_000
            slider.coordinate(withNormalizedOffset: CGVector(dx: thumb, dy: 0.5))
                .press(forDuration: 0.4, thenDragTo: slider.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.5)))
            if attempt < 2,
               (try? waitForStatus(status, "Drag attempt \(attempt + 1)", timeout: 4) {
                   $0.phase == "Paused" && $0.item == first && (300_000...900_000).contains($0.milliseconds)
               }) != nil {
                break
            }
        }
        _ = try waitForStatus(status, "Drag to the middle") {
            $0.phase == "Paused" && $0.item == first && (300_000...900_000).contains($0.milliseconds)
        }
        attach(app, "Dragged to the middle")

        // The browser's WebView can keep exposing the fixture page's own Play button behind the receiver form.
        press(app.collectionViews.buttons["Play"].firstMatch, in: app)
        try waitForProgress(status, "Resume", item: first)

        let subtitles = app.buttons.matching(NSPredicate(format: "label BEGINSWITH 'Subtitles on TV'")).firstMatch
        let spanish = app.buttons["Spanish (es)"]
        let chosen = app.buttons.matching(NSPredicate(
            format: "label BEGINSWITH 'Subtitles on TV' AND (label CONTAINS 'Spanish' OR value CONTAINS 'Spanish')")).firstMatch
        for _ in 0..<3 where !chosen.exists {
            press(subtitles, in: app)
            guard spanish.waitForExistence(timeout: 10) else { continue }
            let hittable = NSPredicate(format: "exists == true AND isHittable == true")
            let ready = XCTNSPredicateExpectation(predicate: hittable, object: spanish)
            if XCTWaiter.wait(for: [ready], timeout: 5) == .completed, spanish.isHittable {
                spanish.tap()
                if waitForExistence(chosen, timeout: 10) { break }
            }
        }
        XCTAssertTrue(waitForExistence(chosen, timeout: 20), "The TV did not confirm the chosen subtitles")
        attach(app, "Spanish subtitles chosen")

        for video in 2...3 {
            openReceiver(video: video, in: app)
            press(app.buttons["Add selected source to TV queue"], in: app)
            reveal(app.staticTexts["\(video) items in TV queue"], in: app)
        }
        press(queueRow(3, in: app), in: app)
        let third = try waitForStatus(status, "Jump to the third video", timeout: 60) { $0.phase == "Playing" && $0.item != first && $0.item != "-" }.item
        reveal(queueRow(1, in: app), in: app)
        XCTAssertFalse(queueRow(1, in: app).isSelected)
        reveal(queueRow(3, in: app), in: app)
        XCTAssertTrue(queueRow(3, in: app).isSelected)
        attach(app, "Third video from the queue")

        let remove = app.buttons["Remove Remote video 2 from TV queue"]
        for _ in 0..<3 where !remove.exists {
            reveal(queueRow(2, in: app), in: app)
            queueRow(2, in: app).swipeLeft()
            if waitForExistence(remove, timeout: 10) { break }
        }
        XCTAssertTrue(remove.exists, "Swiping queue row 2 did not reveal Remove button")
        remove.tap()
        reveal(app.staticTexts["2 items in TV queue"], in: app)
        try waitForProgress(status, "The third video keeps playing after a removal", item: third)

        openReceiver(video: 2, in: app)
        press(app.buttons["Add selected source to Multiview"], in: app)
        _ = try waitForStatus(status, "Multiview", timeout: 30) { $0.phase == "Multiview" }
        reveal(queueRow(1, in: app), in: app)
        XCTAssertFalse(queueRow(1, in: app).isEnabled)
        reveal(app.staticTexts["The queue waits until you exit Multiview."], in: app)
        attach(app, "Multiview remote")
        press(app.buttons["Exit Multiview"], in: app)
        try waitForProgress(status, "The queue resumes after Multiview", item: third, timeout: 60)

        press(app.buttons["Stop playback"], in: app)
        let stop = app.buttons["Stop and Clear Queue"]
        XCTAssertTrue(stop.waitForExistence(timeout: 10))
        attach(app, "Stop question")
        stop.tap()
        _ = try waitForStatus(status, "Stopped") { $0.phase == "Idle" && $0.item == "-" }
        reveal(app.staticTexts["0 items in TV queue"], in: app)

        press(app.buttons["Disconnect"], in: app)
        connect(app, "The TV was not listed after disconnecting")
        // Nobody answers on the TV here, so a second question there would leave the phone waiting.
        _ = try waitForStatus(status, "Reconnection without approval", timeout: 30) { $0.phase == "Idle" && $0.item == "-" }

        press(app.buttons["Forget this TV"], in: app)
        let forget = app.buttons["Forget TV"]
        XCTAssertTrue(forget.waitForExistence(timeout: 10))
        forget.tap()
        connect(app, "The TV was not listed after forgetting it")
        XCTAssertTrue(waitForExistence(app.staticTexts["Connection declined on the TV. Select it to request approval again."], timeout: 90),
                      "The phone did not report that the TV declined")
        attach(app, "Declined after forgetting")
        app.terminate()
    }

    /// Opens the TV panel with one of the page's videos selected.
    private func openReceiver(video: Int, in app: XCUIApplication) {
        let panel = app.navigationBars["Native Apple TV"]
        if panel.exists {
            panel.buttons["Done"].tap()
            XCTAssertTrue(panel.waitForNonExistence(timeout: 10))
        }
        let media = app.buttons["Media: 3"]
        XCTAssertTrue(waitForExistence(media, timeout: 20))
        let list = app.navigationBars["Detected Media"]
        // iOS 26 bottom-bar toolbar items can report an invalid XCTest activation point even when visible.
        media.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.5)).tap()
        if !list.waitForExistence(timeout: 10) {
            media.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.5)).tap()
            XCTAssertTrue(list.waitForExistence(timeout: 10))
        }
        press(app.buttons["Play Remote video \(video)"], in: app)
        let receiver = app.buttons["OpenScreen TV receiver"]
        XCTAssertTrue(receiver.waitForExistence(timeout: 10), "Playback destination picker did not appear")
        receiver.tap()
        XCTAssertTrue(panel.waitForExistence(timeout: 10), "Playback destination picker did not hand off to the TV controls")
    }

    private func connect(_ app: XCUIApplication, _ message: String) {
        let destination = app.buttons["OpenScreen TV"]
        XCTAssertTrue(waitForExistence(destination, timeout: 45), message)
        attach(app, "Nearby TVs discovery")
        destination.tap()
    }

    private func queueRow(_ number: Int, in app: XCUIApplication) -> XCUIElement {
        app.descendants(matching: .any).matching(NSPredicate(
            format: "identifier == 'tvQueueRow' AND label BEGINSWITH %@", "\(number), ")).firstMatch
    }

    /// Rows outside the screen may not exist, so look below first and then back up.
    private func reveal(_ element: XCUIElement, in app: XCUIApplication) {
        _ = waitForExistence(element, timeout: 3)
        let last = app.buttons["Forget this TV"]
        // Each check is a slow query on a loaded simulator, so stop at the first one that finds the element.
        for _ in 0..<8 {
            if isOnScreen(element) { return }
            if isOnScreen(last) { break }
            app.swipeUp(velocity: .slow)
        }
        for _ in 0..<12 {
            if isOnScreen(element) { return }
            app.swipeDown(velocity: .slow)
        }
        XCTAssertTrue(isOnScreen(element), "\(element) is not on screen")
    }

    private func isOnScreen(_ element: XCUIElement) -> Bool { element.exists && element.isHittable }

    private func press(_ element: XCUIElement, in app: XCUIApplication) {
        reveal(element, in: app)
        element.tap()
    }

    private func waitForProgress(_ element: XCUIElement, _ stage: String, item: String, timeout: TimeInterval = 10) throws {
        let start = try waitForStatus(element, stage, timeout: timeout) { $0.phase == "Playing" && $0.item == item }
        _ = try waitForStatus(element, stage, timeout: timeout) {
            $0.phase == "Playing" && $0.item == item && $0.milliseconds >= start.milliseconds + 250
        }
    }

    private struct PlaybackStatus {
        let phase: String
        let milliseconds: Double
        let item: String
    }

    private func readStatus(_ element: XCUIElement) -> PlaybackStatus? {
        guard element.exists, let value = element.value as? String else { return nil }
        let fields = value.split(separator: " ")
        guard fields.count == 3, let milliseconds = Double(fields[1]) else { return nil }
        return PlaybackStatus(phase: String(fields[0]), milliseconds: milliseconds, item: String(fields[2]))
    }

    private func waitForStatus(_ element: XCUIElement, _ stage: String, timeout: TimeInterval = 10,
                               matching: (PlaybackStatus) -> Bool) throws -> PlaybackStatus {
        // A single stalled accessibility query can block for tens of seconds on a loaded simulator.
        // Give stalled read time back to the budget (beyond a 1 s allowance) so one slow read cannot
        // expire the loop before a fresh read observes the matching status; cap total wait at 120 s.
        // The status is the first row of the panel, which does not exist while it is far outside the screen.
        for _ in 0..<8 where !element.exists { XCUIApplication().swipeDown(velocity: .slow) }
        var deadline = Date().addingTimeInterval(timeout)
        let overallDeadline = Date().addingTimeInterval(120)
        repeat {
            let readStarted = Date()
            if let status = readStatus(element), matching(status) { return status }
            let readDuration = Date().timeIntervalSince(readStarted)
            if readDuration > 1 { deadline = deadline.addingTimeInterval(readDuration - 1) }
            RunLoop.current.run(until: Date().addingTimeInterval(0.15))
        } while Date() < deadline && Date() < overallDeadline
        throw PlaybackStatusTimeout(stage: stage, value: element.exists ? element.value as? String : nil)
    }

    // Existence waits used around approval/discovery share the status poll's stall tolerance:
    // a slow accessibility query extends the deadline (beyond a 1 s allowance) instead of
    // consuming the whole wait, with at least a 60 s stall-recovery headroom over `timeout`.
    private func waitForExistence(_ element: XCUIElement, timeout: TimeInterval) -> Bool {
        var deadline = Date().addingTimeInterval(timeout)
        let overallDeadline = Date().addingTimeInterval(max(120, timeout + 60))
        repeat {
            let readStarted = Date()
            if element.exists { return true }
            let readDuration = Date().timeIntervalSince(readStarted)
            if readDuration > 1 { deadline = deadline.addingTimeInterval(readDuration - 1) }
            RunLoop.current.run(until: Date().addingTimeInterval(0.15))
        } while Date() < deadline && Date() < overallDeadline
        return false
    }

    private struct PlaybackStatusTimeout: LocalizedError {
        let stage: String
        let value: String?
        var errorDescription: String? { "\(stage) did not reach expected TV status (last value: \(value ?? "none"))" }
    }

    /// Asks `scripts/test-coordinated-playback.sh`, which follows this test's log, for a picture of the phone.
    /// XCTest's own screenshot can time out on a loaded simulator, and that ends the test even when the
    /// failure is expected. The test was then reported as passed without having run to its end.
    private func attach(_ app: XCUIApplication, _ name: String) {
        XCTContext.runActivity(named: "Picture: \(name)") { _ in
            // Keep this screen up while the script takes it. A late or missing picture changes no result.
            RunLoop.current.run(until: Date().addingTimeInterval(3))
        }
    }
}
