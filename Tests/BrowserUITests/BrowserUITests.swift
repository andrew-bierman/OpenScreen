import XCTest

@MainActor final class BrowserUITests: XCTestCase {
    private func launchWithVideo() -> XCUIApplication {
        continueAfterFailure = false
        let app = XCUIApplication()
        app.launchArguments = ["--fixture-url", "http://127.0.0.1:8765/dynamic"]
        app.launch()
        let media = app.buttons.matching(NSPredicate(format: "label BEGINSWITH 'Media:'")).firstMatch
        XCTAssertTrue(media.waitForExistence(timeout: 30))
        let discovered = XCTNSPredicateExpectation(predicate: NSPredicate(format: "label != 'Media: 0'"), object: media)
        XCTAssertEqual(XCTWaiter.wait(for: [discovered], timeout: 45), .completed)
        return app
    }

    private func openMedia(_ app: XCUIApplication) {
        let media = app.buttons.matching(NSPredicate(format: "label BEGINSWITH 'Media:' AND label != 'Media: 0'")).firstMatch
        XCTAssertTrue(media.waitForExistence(timeout: 10))
        // iOS 26 bottom-bar toolbar items can report an invalid XCTest activation point even when visible.
        media.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.5)).tap()
        if !app.navigationBars["Detected Media"].waitForExistence(timeout: 10) {
            media.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.5)).tap()
            XCTAssertTrue(app.navigationBars["Detected Media"].waitForExistence(timeout: 10))
        }
    }

    private func tap(_ button: XCUIElement) {
        XCTAssertTrue(button.waitForExistence(timeout: 10))
        button.tap()
    }

    private func chooseRoute(_ route: String, in app: XCUIApplication) {
        openMedia(app)
        tap(app.buttons["Play"].firstMatch)
        tap(app.buttons[route])
    }

    func testDiscoverAndPlayFixture() {
        let app = launchWithVideo()
        let browser = XCTAttachment(screenshot: app.screenshot()); browser.name = "Protected browser"; browser.lifetime = .keepAlways; add(browser)
        chooseRoute("This device or AirPlay", in: app)
        XCTAssertTrue(app.navigationBars["Now Playing"].waitForExistence(timeout: 10))
        let playback = XCTAttachment(screenshot: app.screenshot()); playback.name = "Native playback"; playback.lifetime = .keepAlways; add(playback)
    }
    func testQueueDeduplicatesAndStopClearsPlayer() {
        let app = launchWithVideo()
        openMedia(app)
        let enqueue = app.buttons["Add to Queue"].firstMatch
        tap(enqueue)
        tap(enqueue)
        tap(app.buttons["Done"])
        let queue = app.buttons["Now Playing · 1 queued"]
        tap(queue)
        tap(app.buttons["Play queue"])
        tap(app.buttons["Stop"])
        XCTAssertTrue(app.navigationBars["Now Playing"].waitForNonExistence(timeout: 10))
        XCTAssertFalse(queue.exists)
        openMedia(app)
    }

    func testPrivateTabIsLabeledAndCanClose() {
        let app = launchWithVideo()
        tap(app.buttons["Tabs"])
        tap(app.buttons["New Private Tab"])
        XCTAssertTrue(app.navigationBars["Private Browser"].waitForExistence(timeout: 5))
        XCTAssertTrue(app.buttons["Media: 0"].waitForExistence(timeout: 5))
        tap(app.buttons["Library"])
        let bookmark = app.buttons["Bookmark Current Page"]
        XCTAssertTrue(bookmark.waitForExistence(timeout: 5))
        XCTAssertFalse(bookmark.isEnabled)
        tap(app.buttons["Done"])
        let attachment = XCTAttachment(screenshot: app.screenshot()); attachment.name = "Private browser"; attachment.lifetime = .keepAlways; add(attachment)
        tap(app.buttons["Tabs"])
        let close = app.buttons.matching(identifier: "Close")
        XCTAssertTrue(close.element(boundBy: 1).waitForExistence(timeout: 5))
        XCTAssertEqual(close.count, 2)
        // The new private tab follows the original browser tab.
        close.element(boundBy: 1).tap()
        XCTAssertTrue(close.element(boundBy: 1).waitForNonExistence(timeout: 5))
        XCTAssertEqual(close.count, 1)
        tap(app.buttons["Done"])
        XCTAssertTrue(app.navigationBars["OpenScreen"].waitForExistence(timeout: 5))
        XCTAssertFalse(app.navigationBars["Private Browser"].exists)
        openMedia(app)
        XCTAssertTrue(app.buttons["Play"].firstMatch.waitForExistence(timeout: 5))
    }
    func testSelectedSourceRoutesToOfficialCastControlsWithoutAutoLoading() {
        let app = launchWithVideo()
        XCTAssertTrue(app.buttons["googleCastButton"].firstMatch.waitForExistence(timeout: 20))
        chooseRoute("Chromecast or Google TV", in: app)
        XCTAssertTrue(app.navigationBars["Google Cast"].waitForExistence(timeout: 10))
        XCTAssertTrue(app.buttons["Play selected source"].waitForExistence(timeout: 5))
        XCTAssertFalse(app.buttons["Play selected source"].isEnabled)
        let attachment = XCTAttachment(screenshot: app.screenshot())
        attachment.name = "Official Cast sender - no receiver connected"
        attachment.lifetime = .keepAlways
        add(attachment)
    }

    func testNativeTVPickerUsesNearbyDiscoveryWithoutCodeEntry() {
        let app = launchWithVideo()
        chooseRoute("OpenScreen TV receiver", in: app)
        XCTAssertTrue(app.navigationBars["Native Apple TV"].waitForExistence(timeout: 10))
        XCTAssertTrue(app.staticTexts["Nearby TVs"].exists)
        XCTAssertEqual(app.secureTextFields.count, 0)
        XCTAssertFalse(app.buttons["Pair"].exists)
        let attachment = XCTAttachment(screenshot: app.screenshot())
        attachment.name = "Nearby TV picker - no code entry"
        attachment.lifetime = .keepAlways
        add(attachment)
    }

}
