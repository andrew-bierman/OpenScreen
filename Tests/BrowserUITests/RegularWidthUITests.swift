import XCTest

/// Inspector layouts appear only at regular width, so these run on an iPad simulator.
@MainActor final class RegularWidthUITests: XCTestCase {
    private func launch() throws -> XCUIApplication {
        try XCTSkipUnless(UIDevice.current.userInterfaceIdiom == .pad, "Requires an iPad simulator.")
        continueAfterFailure = false
        XCUIDevice.shared.orientation = .portrait
        let app = XCUIApplication()
        app.launchArguments = ["--fixture-url", "http://127.0.0.1:8765/dynamic"]
        app.launch()
        let media = app.buttons.matching(NSPredicate(format: "label BEGINSWITH 'Media:' AND label != 'Media: 0'")).firstMatch
        XCTAssertTrue(media.waitForExistence(timeout: 75))
        return app
    }

    private func tap(_ element: XCUIElement) {
        XCTAssertTrue(element.waitForExistence(timeout: 10))
        element.tap()
    }

    private func openReceiver(_ app: XCUIApplication) {
        tap(app.buttons.matching(NSPredicate(format: "label BEGINSWITH 'Media:'")).firstMatch)
        tap(app.buttons["Play"].firstMatch)
        tap(app.buttons["OpenScreen TV receiver"])
        XCTAssertTrue(app.navigationBars["Native Apple TV"].waitForExistence(timeout: 10))
    }

    func testEveryInspectorClosesWithDone() throws {
        let app = try launch()
        for (button, title) in [("Library", "Library"), ("Tabs", "Tabs"), ("Media:", "Detected Media")] {
            tap(app.buttons.matching(NSPredicate(format: "label BEGINSWITH %@", button)).firstMatch)
            let bar = app.navigationBars[title]
            XCTAssertTrue(bar.waitForExistence(timeout: 10), title)
            tap(bar.buttons["Done"])
            XCTAssertTrue(bar.waitForNonExistence(timeout: 10), title)
        }
        openReceiver(app)
        let receiver = app.navigationBars["Native Apple TV"]
        tap(receiver.buttons["Done"])
        XCTAssertTrue(receiver.waitForNonExistence(timeout: 10))
    }

    func testOnlyOneInspectorIsOpenAndItSurvivesRotation() throws {
        let app = try launch()
        openReceiver(app)
        XCUIDevice.shared.orientation = .landscapeLeft
        XCTAssertTrue(app.navigationBars["Native Apple TV"].waitForExistence(timeout: 10))
        let attachment = XCTAttachment(screenshot: app.screenshot())
        attachment.name = "Receiver inspector"
        attachment.lifetime = .keepAlways
        add(attachment)
        tap(app.buttons["Library"])
        XCTAssertTrue(app.navigationBars["Library"].waitForExistence(timeout: 10))
        XCTAssertTrue(app.navigationBars["Native Apple TV"].waitForNonExistence(timeout: 10))
        XCUIDevice.shared.orientation = .portrait
    }
}
