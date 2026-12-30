import XCTest

@MainActor final class ExpandedCoverageUITests: XCTestCase {
    override class func setUp() {
        super.setUp()
        MainActor.assumeIsolated { WebKitWarmUp.run() }
    }

    private func launchWithVideo(_ extraArguments: [String] = [], page: String = "dynamic") -> XCUIApplication {
        continueAfterFailure = false
        let app = XCUIApplication()
        app.launchArguments = ["--fixture-url", "http://127.0.0.1:8765/\(page)"] + extraArguments
        app.launch()
        let media = app.buttons.matching(NSPredicate(format: "label BEGINSWITH 'Media:'")).firstMatch
        XCTAssertTrue(media.waitForExistence(timeout: 150))
        let discovered = XCTNSPredicateExpectation(predicate: NSPredicate(format: "label != 'Media: 0'"), object: media)
        XCTAssertEqual(XCTWaiter.wait(for: [discovered], timeout: 300), .completed)
        return app
    }

    private func tap(_ element: XCUIElement) {
        XCTAssertTrue(element.waitForExistence(timeout: 10))
        element.tap()
    }

    private func openToolbarSheet(buttonPredicate: NSPredicate, title: String, in app: XCUIApplication) {
        let button = app.buttons.matching(buttonPredicate).firstMatch
        XCTAssertTrue(button.waitForExistence(timeout: 10), "Expected toolbar button for \(title)")
        button.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.5)).tap()
        if !app.navigationBars[title].waitForExistence(timeout: 10) {
            button.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.5)).tap()
            XCTAssertTrue(app.navigationBars[title].waitForExistence(timeout: 10), "Expected \(title) navigation bar")
        }
    }

    private func openMedia(_ app: XCUIApplication) {
        openToolbarSheet(
            buttonPredicate: NSPredicate(format: "label BEGINSWITH 'Media:' AND label != 'Media: 0'"),
            title: "Detected Media",
            in: app
        )
    }

    private func openLibrary(_ app: XCUIApplication) {
        openToolbarSheet(
            buttonPredicate: NSPredicate(format: "label == 'Library'"),
            title: "Library",
            in: app
        )
    }

    private func chooseRoute(_ route: String, in app: XCUIApplication) {
        openMedia(app)
        tap(app.buttons["Play"].firstMatch)
        tap(app.buttons[route])
    }

    private func openAddress(_ address: String, in app: XCUIApplication) {
        let field = app.textFields["Website address"]
        tap(field)
        // A tap places the cursor inside the current address, so clear it first.
        let clear = app.buttons["Clear address"]
        if clear.waitForExistence(timeout: 2) { clear.tap() }
        field.typeText(address + "\n")
    }

    private func playbackPosition(_ app: XCUIApplication) -> Double? {
        let row = app.descendants(matching: .any)["localPlayback"].firstMatch
        guard row.exists, let value = row.value as? String else { return nil }
        return value.split(separator: " ").last.flatMap { Double($0) }.map { $0 / 1000 }
    }

    private func waitForPlaybackPosition(_ app: XCUIApplication, timeout: TimeInterval = 30, matching predicate: (Double) -> Bool) -> Double? {
        let deadline = Date().addingTimeInterval(timeout)
        while Date() < deadline {
            if let position = playbackPosition(app), predicate(position) {
                return position
            }
            RunLoop.current.run(until: Date().addingTimeInterval(0.5))
        }
        return playbackPosition(app)
    }

    // MARK: - PlaybackView (±15s skip and speed picker)

    func testPlaybackViewSkipButtonsAndSpeedPicker() {
        let app = launchWithVideo(page: "long")
        chooseRoute("This device or AirPlay", in: app)
        XCTAssertTrue(app.navigationBars["Now Playing"].waitForExistence(timeout: 10))

        guard let start = waitForPlaybackPosition(app, timeout: 60, matching: { $0 >= 1.0 }) else {
            return XCTFail("Playback did not start advancing")
        }

        let forwardButton = app.buttons["Skip forward 15 seconds"]
        tap(forwardButton)
        let afterForward = waitForPlaybackPosition(app, timeout: 15, matching: { $0 >= start + 10 })
        XCTAssertNotNil(afterForward)
        XCTAssertGreaterThanOrEqual(afterForward ?? 0, start + 10, "Expected forward 15s skip to advance position")

        let backButton = app.buttons["Skip back 15 seconds"]
        tap(backButton)
        let jumpedFrom = afterForward ?? (start + 15)
        let afterBack = waitForPlaybackPosition(app, timeout: 15, matching: { $0 <= jumpedFrom - 5 })
        XCTAssertNotNil(afterBack)
        XCTAssertLessThanOrEqual(afterBack ?? jumpedFrom, jumpedFrom - 5, "Expected back 15s skip to rewind position")

        let speedPicker = app.buttons["playbackSpeedPicker"].firstMatch
        tap(speedPicker)
        let onePointFive = app.buttons.matching(NSPredicate(format: "label CONTAINS '1.5'")).firstMatch
        tap(onePointFive)
        XCTAssertTrue(app.staticTexts["1.5×"].waitForExistence(timeout: 5) || (speedPicker.value as? String)?.contains("1.5") == true)
    }

    // MARK: - BrowserMediaView (search and sort)

    func testBrowserMediaViewSearchAndSort() {
        let app = launchWithVideo(page: "embeds")
        openMedia(app)

        // The total varies: discovery also lists playlists the player happens to request.
        func streamCount(_ pattern: String) -> XCUIElement {
            app.staticTexts.matching(NSPredicate(format: "label MATCHES %@", "Available Streams \\(\(pattern)\\)")).firstMatch
        }
        XCTAssertTrue(streamCount("[0-9]+").waitForExistence(timeout: 10))

        // Sort streams by Highest Quality.
        let sortButton = app.buttons["Sort streams"]
        tap(sortButton)
        tap(app.buttons["Highest Quality"])
        // A toolbar menu does not expose its accessibility value on every iOS version, so read the menu.
        tap(sortButton)
        let highest = app.buttons["Highest Quality"]
        XCTAssertTrue(highest.waitForExistence(timeout: 5))
        XCTAssertTrue(highest.isSelected)
        highest.tap()

        // Search filters the list and updates the section count. URL paths are not searched.
        let searchField = app.searchFields["Search streams"]
        tap(searchField)
        searchField.typeText("Progressive")
        XCTAssertTrue(streamCount("1 of [0-9]+").waitForExistence(timeout: 5))

        // Unmatched query displays the empty search state.
        if app.buttons["Clear text"].exists {
            tap(app.buttons["Clear text"])
        }
        searchField.typeText("nonexistent-stream-query")
        XCTAssertTrue(app.staticTexts.matching(NSPredicate(format: "label CONTAINS 'No Results'")).firstMatch.waitForExistence(timeout: 5))
    }

    // MARK: - BrowserLibraryView (search)

    func testBrowserLibraryViewSearchFiltersBookmarksAndHistory() {
        let app = launchWithVideo(["-browser.bookmarks", "", "-browser.history", ""])
        openAddress("http://127.0.0.1:8765/embeds", in: app)
        let media = app.buttons.matching(NSPredicate(format: "label BEGINSWITH 'Media:' AND label != 'Media: 0'")).firstMatch
        XCTAssertTrue(media.waitForExistence(timeout: 30))

        openLibrary(app)
        tap(app.buttons["Bookmark Current Page"])

        let cinemaRow = app.buttons.matching(NSPredicate(format: "label CONTAINS 'OpenScreen test cinema'")).firstMatch
        let embedsRow = app.buttons.matching(NSPredicate(format: "label CONTAINS 'Multiple embedding patterns'")).firstMatch
        XCTAssertTrue(cinemaRow.waitForExistence(timeout: 10))
        XCTAssertTrue(embedsRow.waitForExistence(timeout: 10))

        let searchField = app.searchFields["Search bookmarks and history"]
        tap(searchField)
        searchField.typeText("embedding")
        XCTAssertTrue(embedsRow.waitForExistence(timeout: 5))
        XCTAssertTrue(cinemaRow.waitForNonExistence(timeout: 5))

        if app.buttons["Clear text"].exists {
            tap(app.buttons["Clear text"])
        }
        searchField.typeText("nonexistent-library-entry")
        XCTAssertTrue(app.staticTexts.matching(NSPredicate(format: "label CONTAINS 'No Results'")).firstMatch.waitForExistence(timeout: 5))
    }

    // MARK: - GoogleCastView (private-source guard and disconnected state)

    func testGoogleCastViewShowsPrivateSourceGuardAndDisconnectedState() {
        let app = launchWithVideo()
        openToolbarSheet(buttonPredicate: NSPredicate(format: "label == 'Tabs'"), title: "Tabs", in: app)
        tap(app.collectionViews.buttons["New Private Tab"])
        XCTAssertTrue(app.navigationBars["Private Browser"].waitForExistence(timeout: 10))

        openAddress("http://127.0.0.1:8765/long", in: app)
        let found = app.buttons.matching(NSPredicate(format: "label BEGINSWITH 'Media:' AND label != 'Media: 0'")).firstMatch
        XCTAssertTrue(found.waitForExistence(timeout: 150))

        chooseRoute("Chromecast or Google TV", in: app)
        XCTAssertTrue(app.navigationBars["Google Cast"].waitForExistence(timeout: 10))
        XCTAssertTrue(app.staticTexts["Use the Cast button to connect. The receiver fetches the selected video directly."].exists)
        XCTAssertTrue(
            app.staticTexts.matching(NSPredicate(format: "label CONTAINS 'Private sources are unavailable for Google Cast'")).firstMatch.waitForExistence(timeout: 5)
        )
        XCTAssertFalse(app.buttons["Play selected source"].exists)
        XCTAssertFalse(app.buttons["Add selected source to Cast queue"].exists)
    }
}
