import XCTest

/// Inspector layouts appear only at regular width, so these run on an iPad simulator.
@MainActor final class RegularWidthUITests: XCTestCase {
    override class func setUp() {
        super.setUp()
        MainActor.assumeIsolated {
            if UIDevice.current.userInterfaceIdiom == .pad { WebKitWarmUp.run() }
        }
    }

    private func launch() throws -> XCUIApplication {
        try XCTSkipUnless(UIDevice.current.userInterfaceIdiom == .pad, "Requires an iPad simulator.")
        continueAfterFailure = false
        XCUIDevice.shared.orientation = .portrait
        let app = XCUIApplication()
        app.launchArguments = ["--fixture-url", "http://127.0.0.1:8765/dynamic"]
        app.launch()
        let media = app.buttons.matching(NSPredicate(format: "label BEGINSWITH 'Media:' AND label != 'Media: 0'")).firstMatch
        // WebKit's first page load on a freshly booted CI simulator can take over a minute.
        XCTAssertTrue(media.waitForExistence(timeout: 150))
        return app
    }

    private func tap(_ element: XCUIElement) {
        XCTAssertTrue(element.waitForExistence(timeout: 10))
        element.tap()
    }

    private func openPanel(buttonPrefix: String, title: String, in app: XCUIApplication) -> XCUIElement {
        let button = app.buttons.matching(NSPredicate(format: "label BEGINSWITH %@", buttonPrefix)).firstMatch
        let bar = app.navigationBars[title]
        XCTAssertTrue(button.waitForExistence(timeout: 10), buttonPrefix)
        for attempt in 0..<3 {
            // iOS 26 floating bottom-bar toolbar items can drop a synthetic tap or report
            // an invalid XCTest activation point even when visible.
            if attempt == 0 && button.isHittable {
                button.tap()
            } else {
                button.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.5)).tap()
            }
            if bar.waitForExistence(timeout: 10) {
                return bar
            }
        }
        XCTFail("Panel \(title) did not open after tapping \(buttonPrefix)")
        return bar
    }

    private func openReceiver(_ app: XCUIApplication) {
        _ = openPanel(buttonPrefix: "Media:", title: "Detected Media", in: app)
        tap(app.buttons["Play"].firstMatch)
        tap(app.buttons["OpenScreen TV receiver"])
        XCTAssertTrue(app.navigationBars["Native Apple TV"].waitForExistence(timeout: 10))
    }

    func testEveryInspectorClosesWithDone() throws {
        let app = try launch()
        for (button, title) in [("Library", "Library"), ("Tabs", "Tabs"), ("Media:", "Detected Media")] {
            let bar = openPanel(buttonPrefix: button, title: title, in: app)
            let attachment = XCTAttachment(screenshot: app.screenshot())
            attachment.name = "\(title) inspector"
            attachment.lifetime = .keepAlways
            add(attachment)
            tap(bar.buttons["Done"])
            XCTAssertTrue(bar.waitForNonExistence(timeout: 10), title)
        }
        openReceiver(app)
        let receiver = app.navigationBars["Native Apple TV"]
        tap(receiver.buttons["Done"])
        XCTAssertTrue(receiver.waitForNonExistence(timeout: 10))
    }

    func testOpeningLibraryReplacesReceiverInspector() throws {
        let app = try launch()
        openReceiver(app)
        let attachment = XCTAttachment(screenshot: app.screenshot())
        attachment.name = "Receiver inspector"
        attachment.lifetime = .keepAlways
        add(attachment)
        _ = openPanel(buttonPrefix: "Library", title: "Library", in: app)
        XCTAssertTrue(app.navigationBars["Native Apple TV"].waitForNonExistence(timeout: 10))
    }
}
