import XCTest

@MainActor final class BrowserUITests: XCTestCase {
    func testDiscoverAndPlayFixture() throws {
        let app = XCUIApplication()
        app.launchArguments = ["--fixture-url", "http://127.0.0.1:8765/dynamic"]
        app.launch()
        let media = app.buttons.matching(NSPredicate(format: "label BEGINSWITH 'Media:'")).firstMatch
        XCTAssertTrue(media.waitForExistence(timeout: 30))
        let discovered = XCTNSPredicateExpectation(predicate: NSPredicate(format: "label != 'Media: 0'"), object: media)
        XCTAssertEqual(XCTWaiter.wait(for: [discovered], timeout: 30), .completed)
        let browser = XCTAttachment(screenshot: app.screenshot()); browser.name = "Protected browser"; browser.lifetime = .keepAlways; add(browser)
        media.tap()
        let play = app.buttons["Play"].firstMatch
        XCTAssertTrue(play.waitForExistence(timeout: 5)); play.tap()
        let local = app.buttons["This device or AirPlay"]
        XCTAssertTrue(local.waitForExistence(timeout: 5)); local.tap()
        XCTAssertTrue(app.navigationBars["Now Playing"].waitForExistence(timeout: 10))
        let playback = XCTAttachment(screenshot: app.screenshot()); playback.name = "Native playback"; playback.lifetime = .keepAlways; add(playback)
    }
    func testPrivateTabIsLabeledAndCanClose() {
        let app = XCUIApplication(); app.launch()
        app.buttons["Tabs"].tap()
        app.buttons["New Private Tab"].tap()
        XCTAssertTrue(app.navigationBars["Private Browser"].waitForExistence(timeout: 5))
        let attachment = XCTAttachment(screenshot: app.screenshot()); attachment.name = "Private browser"; attachment.lifetime = .keepAlways; add(attachment)
        app.buttons["Tabs"].tap()
        app.buttons["Close"].firstMatch.tap()
    }
    func testSelectedSourceRoutesToOfficialCastControlsWithoutAutoLoading() {
        let app = XCUIApplication()
        app.launchArguments = ["--fixture-url", "http://127.0.0.1:8765/dynamic"]
        app.launch()
        XCTAssertTrue(app.buttons["googleCastButton"].firstMatch.waitForExistence(timeout: 20))
        let media = app.buttons.matching(NSPredicate(format: "label BEGINSWITH 'Media:'")).firstMatch
        XCTAssertTrue(media.waitForExistence(timeout: 30))
        let discovered = XCTNSPredicateExpectation(predicate: NSPredicate(format: "label != 'Media: 0'"), object: media)
        XCTAssertEqual(XCTWaiter.wait(for: [discovered], timeout: 30), .completed)
        media.tap()
        let play = app.buttons["Play"].firstMatch
        XCTAssertTrue(play.waitForExistence(timeout: 5)); play.tap()
        let cast = app.buttons["Chromecast or Google TV"]
        XCTAssertTrue(cast.waitForExistence(timeout: 5)); cast.tap()
        XCTAssertTrue(app.navigationBars["Google Cast"].waitForExistence(timeout: 10))
        XCTAssertFalse(app.buttons["Play selected source"].isEnabled)
        let attachment = XCTAttachment(screenshot: app.screenshot())
        attachment.name = "Official Cast sender - no receiver connected"
        attachment.lifetime = .keepAlways
        add(attachment)
    }

    func testNativeTVPickerUsesNearbyDiscoveryWithoutCodeEntry() {
        let app = XCUIApplication()
        app.launchArguments = ["--fixture-url", "http://127.0.0.1:8765/dynamic"]
        app.launch()
        let media = app.buttons.matching(NSPredicate(format: "label BEGINSWITH 'Media:'")).firstMatch
        XCTAssertTrue(media.waitForExistence(timeout: 30))
        let discovered = XCTNSPredicateExpectation(predicate: NSPredicate(format: "label != 'Media: 0'"), object: media)
        XCTAssertEqual(XCTWaiter.wait(for: [discovered], timeout: 30), .completed)
        media.tap()
        let play = app.buttons["Play"].firstMatch
        XCTAssertTrue(play.waitForExistence(timeout: 5)); play.tap()
        let tv = app.buttons["OpenScreen TV receiver"]
        XCTAssertTrue(tv.waitForExistence(timeout: 5)); tv.tap()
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
