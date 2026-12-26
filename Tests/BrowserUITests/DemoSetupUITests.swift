import XCTest

/// Runs without the fixture server, like a first launch in App Review.
@MainActor final class DemoSetupUITests: XCTestCase {
    private func launch() -> XCUIApplication {
        continueAfterFailure = false
        let app = XCUIApplication()
        app.launch()
        return app
    }

    private func tap(_ element: XCUIElement, in app: XCUIApplication? = nil) {
        // The form creates rows as they scroll into view, so scroll before requiring the element.
        if let app, !element.waitForExistence(timeout: 5) || !element.isHittable {
            for _ in 0..<5 where !element.exists || !element.isHittable { app.swipeUp() }
        }
        XCTAssertTrue(element.waitForExistence(timeout: 30))
        element.tap()
    }

    private func attach(_ name: String, _ app: XCUIApplication) {
        let attachment = XCTAttachment(screenshot: app.screenshot())
        attachment.name = name
        attachment.lifetime = .keepAlways
        add(attachment)
    }

    func testStartPagePlaysSampleInOneTap() {
        let app = launch()
        tap(app.buttons["Play Sample Video"])
        let player = app.navigationBars["Now Playing"]
        XCTAssertTrue(player.waitForExistence(timeout: 10))
        attach("Sample playback", app)
        tap(player.buttons["Stop"])
        XCTAssertTrue(player.waitForNonExistence(timeout: 10))
    }

    func testLibraryMenuOpensTheSimulatedTV() {
        let app = launch()
        let library = app.buttons["Library"]
        XCTAssertTrue(library.waitForExistence(timeout: 30))
        // iOS 26 bottom-bar toolbar items can report an invalid XCTest activation point even when visible.
        library.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.5)).tap()
        let bar = app.navigationBars["Library"]
        XCTAssertTrue(bar.waitForExistence(timeout: 10))
        tap(bar.buttons["Demo"])
        // The start page behind the panel can expose a button with the same label, so take the hittable one.
        let items = app.buttons.matching(identifier: "Try a Simulated TV")
        XCTAssertTrue(items.firstMatch.waitForExistence(timeout: 10))
        guard let item = items.allElementsBoundByIndex.last(where: { $0.isHittable }) else {
            return XCTFail("The Demo menu did not open")
        }
        item.tap()
        XCTAssertTrue(app.navigationBars["Simulated TV"].waitForExistence(timeout: 10))
    }

    func testSimulatedTVFindApproveAndPlay() {
        let app = launch()
        tap(app.buttons["Try a Simulated TV"])
        let bar = app.navigationBars["Simulated TV"]
        XCTAssertTrue(bar.waitForExistence(timeout: 10))
        let tv = app.buttons["Simulated TV"]
        tap(tv)
        XCTAssertFalse(app.buttons["Sample: Fractal"].exists, "Nothing can be sent before approval")
        tap(app.buttons["Decline"])
        tap(tv)
        attach("Simulated TV approval", app)
        tap(app.buttons["Allow"])
        tap(app.buttons["Sample: Fractal"], in: app)
        let surface = app.descendants(matching: .any).matching(identifier: "multiviewVideoSurface")
            .matching(NSPredicate(format: "value == %@", "Video ready")).firstMatch
        XCTAssertTrue(surface.waitForExistence(timeout: 30))
        attach("Simulated TV playing", app)
        tap(app.buttons["Pause"], in: app)
        let paused = app.descendants(matching: .any).matching(identifier: "simulatedPlaybackStatus")
            .matching(NSPredicate(format: "value == %@", "Paused")).firstMatch
        XCTAssertTrue(paused.waitForExistence(timeout: 10))
        tap(app.buttons["Disconnect"], in: app)
        XCTAssertTrue(tv.waitForExistence(timeout: 10))
        tap(bar.buttons["Done"])
        XCTAssertTrue(bar.waitForNonExistence(timeout: 10))
    }
}
