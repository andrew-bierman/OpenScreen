import XCTest

@MainActor final class BrowserPageActionsUITests: XCTestCase {
    private let actions = ["Find on Page", "Share", "Copy Link"]

    override class func setUp() {
        super.setUp()
        MainActor.assumeIsolated { WebKitWarmUp.run() }
    }

    private func launch(_ arguments: [String] = []) -> XCUIApplication {
        continueAfterFailure = false
        let app = XCUIApplication()
        app.launchArguments = arguments
        app.launch()
        return app
    }

    private func openSiteMenu(_ app: XCUIApplication) {
        let menu = app.buttons["Protection on"].firstMatch
        // The label changes once the content filter has compiled.
        XCTAssertTrue(menu.waitForExistence(timeout: 60))
        menu.tap()
        XCTAssertTrue(app.buttons["Request Desktop Website"].waitForExistence(timeout: 10))
    }

    func testSiteMenuFindsTextOnThePage() {
        let app = launch(["--fixture-url", "http://127.0.0.1:8765/dynamic"])
        XCTAssertTrue(app.webViews.staticTexts["Test cinema"].waitForExistence(timeout: 150))
        openSiteMenu(app)
        for action in actions {
            let button = app.buttons[action].firstMatch
            XCTAssertTrue(button.waitForExistence(timeout: 5), action)
            XCTAssertTrue(button.isEnabled, action)
        }
        app.buttons["Find on Page"].firstMatch.tap()

        // The system find bar's field is the only one besides the address.
        let findField = app.descendants(matching: .any).matching(NSPredicate(
            format: "(elementType == %lu OR elementType == %lu) AND label != 'Website address'",
            XCUIElement.ElementType.searchField.rawValue, XCUIElement.ElementType.textField.rawValue
        )).firstMatch
        XCTAssertTrue(findField.waitForExistence(timeout: 10))
        findField.typeText("synthetic")
        XCTAssertEqual(findField.value as? String, "synthetic")
        // Typing there must not put the address field into its editing state.
        XCTAssertFalse(app.buttons["Clear address"].exists)
        XCTAssertEqual(app.textFields["Website address"].value as? String, "http://127.0.0.1:8765/dynamic")
    }

    func testStartPageHasNoPageActions() {
        let app = launch()
        XCTAssertTrue(app.staticTexts["Browse to find video"].waitForExistence(timeout: 15))
        openSiteMenu(app)
        for action in actions { XCTAssertFalse(app.buttons[action].exists, action) }
    }
}
