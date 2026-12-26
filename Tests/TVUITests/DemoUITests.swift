import XCTest

/// Runs with the TV remote only: no phone or fixture server.
@MainActor final class DemoUITests: XCTestCase {
    private func launch() -> XCUIApplication {
        continueAfterFailure = false
        let app = XCUIApplication()
        app.launch()
        XCTAssertTrue(app.staticTexts["Ready to connect"].waitForExistence(timeout: 30))
        return app
    }

    /// Every control row is at the bottom, so go down past any tiles and then across the row.
    private func select(_ button: XCUIElement) {
        XCTAssertTrue(button.waitForExistence(timeout: 30))
        for direction in [XCUIRemote.Button.down, .down, .down, .left, .left, .left, .right, .right, .right, .right] {
            if button.hasFocus { break }
            XCUIRemote.shared.press(direction)
        }
        XCTAssertTrue(button.hasFocus, "\(button) did not receive focus")
        XCUIRemote.shared.press(.select)
    }

    private func waitForVideo(_ count: Int, in app: XCUIApplication) {
        let ready = app.descendants(matching: .any).matching(identifier: "multiviewVideoSurface")
            .matching(NSPredicate(format: "value == %@", "Video ready"))
        let playing = XCTNSPredicateExpectation(predicate: NSPredicate(format: "count == %d", count), object: ready)
        XCTAssertEqual(XCTWaiter.wait(for: [playing], timeout: 60), .completed)
        let attachment = XCTAttachment(screenshot: app.screenshot())
        attachment.name = "TV demo with \(count) video(s)"
        attachment.lifetime = .keepAlways
        add(attachment)
    }

    func testSampleVideoPlaysAndExits() {
        let app = launch()
        select(app.buttons["Play Sample Video"])
        waitForVideo(1, in: app)
        select(app.buttons["Exit Demo"])
        XCTAssertTrue(app.staticTexts["Ready to connect"].waitForExistence(timeout: 10))
    }

    func testMultiviewDemoPlaysFourVideosAndExits() {
        let app = launch()
        select(app.buttons["Try Multiview"])
        waitForVideo(4, in: app)
        select(app.buttons["Exit Multiview"])
        XCTAssertTrue(app.staticTexts["Ready to connect"].waitForExistence(timeout: 10))
    }
}
