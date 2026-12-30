import XCTest

@MainActor final class BrowserUITests: XCTestCase {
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
        // WebKit's first page load on a freshly booted CI simulator can take over a minute, and on a loaded
        // runner it exceeded the previous 150 s wait (run 51303865754 on 88c724a).
        XCTAssertTrue(media.waitForExistence(timeout: 150))
        let discovered = XCTNSPredicateExpectation(predicate: NSPredicate(format: "label != 'Media: 0'"), object: media)
        XCTAssertEqual(XCTWaiter.wait(for: [discovered], timeout: 300), .completed, discoveryDiagnostics(app))
        return app
    }

    /// Shows which step stalled: protection still compiling, the page still loading, or a loaded page without media.
    private func discoveryDiagnostics(_ app: XCUIApplication) -> String {
        "No media found. protectionReady=\(app.buttons["Protection on"].exists) "
            + "loading=\(app.navigationBars.buttons["Stop"].exists) startPage=\(app.staticTexts["Browse to find video"].exists) "
            + "pageShown=\(app.webViews.staticTexts["Test cinema"].exists)"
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

    private func openNewPrivateTab(_ app: XCUIApplication) {
        let tabs = app.buttons["Tabs"]
        XCTAssertTrue(tabs.waitForExistence(timeout: 10))
        // iOS 26 bottom-bar toolbar items can report an invalid XCTest activation point even when visible.
        tabs.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.5)).tap()
        // The keyboard shortcuts add an unseen button of the same name, so look in the list.
        let newPrivateTab = app.collectionViews.buttons["New Private Tab"]
        if !newPrivateTab.waitForExistence(timeout: 10) {
            tabs.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.5)).tap()
            XCTAssertTrue(newPrivateTab.waitForExistence(timeout: 10))
        }
        newPrivateTab.tap()
    }

    private func tap(_ button: XCUIElement) {
        XCTAssertTrue(button.waitForExistence(timeout: 10))
        button.tap()
    }

    /// A wide landscape phone shows a panel as a side column; a portrait phone shows a sheet. Phones that stay
    /// compact in landscape keep the sheet, so the column is only checked where it is expected.
    private func assertPanelLayout(_ panel: XCUIElement, in app: XCUIApplication, _ message: String) {
        let width = app.frame.width
        if width >= 900 {
            XCTAssertLessThan(panel.frame.width, width / 2, "Panel should be a side column: \(message)")
        } else if width < 500 {
            XCTAssertGreaterThan(panel.frame.width, width * 0.8, "Panel should be a sheet: \(message)")
        }
    }

    private func attachScreenshot(_ app: XCUIApplication, _ name: String) {
        let attachment = XCTAttachment(screenshot: app.screenshot())
        attachment.name = name
        attachment.lifetime = .keepAlways
        add(attachment)
    }

    private func chooseRoute(_ route: String, in app: XCUIApplication) {
        openMedia(app)
        tap(app.buttons["Play"].firstMatch)
        tap(app.buttons[route])
    }

    /// Seconds played on this device, from the Debug-only value of the "Playing on" row.
    private func playbackPosition(_ app: XCUIApplication) -> Double? {
        let row = app.descendants(matching: .any)["localPlayback"].firstMatch
        guard row.exists, let value = row.value as? String else { return nil }
        return value.split(separator: " ").last.flatMap { Double($0) }.map { $0 / 1000 }
    }

    /// Requires the picture to move, not only the player to open.
    private func assertPlaybackAdvances(_ app: XCUIApplication) {
        let deadline = Date().addingTimeInterval(90)
        var start: Double?
        while Date() < deadline {
            if let position = playbackPosition(app), position > 0 {
                if let start, position >= start + 1 { return }
                if start == nil { start = position }
            }
            RunLoop.current.run(until: Date().addingTimeInterval(0.5))
        }
        XCTFail("Playback did not advance. first=\(String(describing: start)) last=\(String(describing: playbackPosition(app)))")
    }

    private func openAddress(_ address: String, in app: XCUIApplication) {
        let field = app.textFields["Website address"]
        for attempt in 0..<2 {
            let hittable = NSPredicate(format: "exists == true AND isHittable == true")
            _ = XCTWaiter.wait(for: [XCTNSPredicateExpectation(predicate: hittable, object: field)], timeout: 10)
            tap(field)
            if attempt > 0, app.buttons["Clear address"].exists {
                tap(app.buttons["Clear address"])
                tap(field)
            }
            // Wait briefly for the keyboard/focus to settle after a sheet dismissal before typing.
            _ = app.keyboards.firstMatch.waitForExistence(timeout: 2)
            field.typeText(address + "\n")
            let value = (field.value as? String) ?? ""
            if value.hasPrefix(address) || app.buttons["Stop"].exists {
                return
            }
        }
    }

    /// Plays a two-minute video from a private tab, next to one normal tab.
    private func launchWithPrivatePlayback() -> XCUIApplication {
        let app = launchWithVideo()
        openNewPrivateTab(app)
        XCTAssertTrue(app.navigationBars["Private Browser"].waitForExistence(timeout: 10))
        openAddress("http://127.0.0.1:8765/long", in: app)
        let found = app.buttons.matching(NSPredicate(format: "label BEGINSWITH 'Media:' AND label != 'Media: 0'")).firstMatch
        XCTAssertTrue(found.waitForExistence(timeout: 150))
        chooseRoute("This device or AirPlay", in: app)
        XCTAssertTrue(app.navigationBars["Now Playing"].waitForExistence(timeout: 10))
        assertPlaybackAdvances(app)
        return app
    }

    private func leaveAndReturn(_ app: XCUIApplication) {
        XCUIDevice.shared.press(.home)
        // With Notification Center open, the first press may only close it.
        if !app.wait(for: .runningBackground, timeout: 5), app.state != .runningBackgroundSuspended {
            XCUIDevice.shared.press(.home)
        }
        XCTAssertTrue(app.wait(for: .runningBackground, timeout: 20) || app.state == .runningBackgroundSuspended)
        app.activate()
        XCTAssertTrue(app.wait(for: .runningForeground, timeout: 20))
    }

    func testDiscoverAndPlayFixture() {
        let app = launchWithVideo(page: "long")
        let browser = XCTAttachment(screenshot: app.screenshot()); browser.name = "Protected browser"; browser.lifetime = .keepAlways; add(browser)
        chooseRoute("This device or AirPlay", in: app)
        XCTAssertTrue(app.navigationBars["Now Playing"].waitForExistence(timeout: 10))
        assertPlaybackAdvances(app)
        let current = app.descendants(matching: .any)["queueRow"].firstMatch
        XCTAssertTrue(current.isSelected)
        XCTAssertTrue(current.label.hasPrefix("Now playing"), current.label)
        let playback = XCTAttachment(screenshot: app.screenshot()); playback.name = "Native playback"; playback.lifetime = .keepAlways; add(playback)
    }

    func testCaptionsShowOnDeviceAndTurnOff() {
        let app = launchWithVideo(["--fixture-subtitles"], page: "captioned")
        chooseRoute("This device or AirPlay", in: app)
        assertPlaybackAdvances(app)
        let overlay = app.staticTexts["localSubtitleOverlay"]
        XCTAssertTrue(overlay.waitForExistence(timeout: 30))
        XCTAssertEqual(overlay.label, "English fixture caption")
        attachScreenshot(app, "Captions on this device")
        let picker = app.buttons.matching(NSPredicate(format: "label BEGINSWITH 'Subtitle track'")).firstMatch
        for _ in 0..<4 where !(picker.exists && picker.isHittable) { app.swipeUp() }
        tap(picker)
        tap(app.buttons["Off"])
        XCTAssertTrue(overlay.waitForNonExistence(timeout: 10))
    }

    func testFramedCaptionsStayOffThePageVideo() {
        let app = launchWithVideo(["--fixture-subtitles"], page: "captioned-frame")
        XCTAssertTrue(app.buttons["Media: 2"].waitForExistence(timeout: 60))
        let overlay = app.staticTexts["localSubtitleOverlay"]
        play("Plain fixture", in: app)
        assertPlaybackAdvances(app)
        XCTAssertFalse(overlay.exists)
        tap(app.navigationBars["Now Playing"].buttons["Stop"])
        XCTAssertTrue(app.navigationBars["Now Playing"].waitForNonExistence(timeout: 10))
        play("Captioned fixture", in: app)
        XCTAssertTrue(overlay.waitForExistence(timeout: 90))
        XCTAssertEqual(overlay.label, "English fixture caption")
    }

    private func play(_ title: String, in app: XCUIApplication) {
        openMedia(app)
        let button = app.buttons.matching(NSPredicate(format: "label == %@", "Play \(title)")).firstMatch
        _ = button.waitForExistence(timeout: 10)
        if !button.isHittable { app.swipeUp() }
        tap(button)
        tap(app.buttons["This device or AirPlay"])
        XCTAssertTrue(app.navigationBars["Now Playing"].waitForExistence(timeout: 10))
    }

    func testLeavingTheAppEndsPrivatePlaybackAndKeepsTabs() {
        let app = launchWithPrivatePlayback()
        leaveAndReturn(app)
        XCTAssertTrue(app.navigationBars["Private Browser"].waitForExistence(timeout: 20))
        XCTAssertTrue(app.navigationBars["Now Playing"].waitForNonExistence(timeout: 10))
        XCTAssertFalse(app.buttons.matching(NSPredicate(format: "label BEGINSWITH 'Now Playing'")).firstMatch.exists)
        tap(app.buttons["Tabs"])
        XCTAssertTrue(app.staticTexts.matching(NSPredicate(format: "label ==[c] 'Open Tabs (2)'")).firstMatch.waitForExistence(timeout: 10))
    }

    func testPrivatePlaybackIsCoveredWhileTheAppIsInactive() {
        let app = launchWithPrivatePlayback()
        let cover = app.staticTexts["Private playback"]
        XCTAssertFalse(cover.exists)
        makeInactive()
        XCTAssertTrue(cover.waitForExistence(timeout: 10))
        // The cover needs a window of its own to lie above anything the player presents.
        let sheetWindows = app.windows.containing(.navigationBar, identifier: "Now Playing")
        XCTAssertEqual(sheetWindows.count, 1)
        XCTAssertEqual(sheetWindows.containing(.staticText, identifier: "Private playback").count, 0)
        leaveAndReturn(app)
        XCTAssertTrue(cover.waitForNonExistence(timeout: 10))
    }

    /// The app switcher makes the app inactive without leaving it. Notification Center would not do: since
    /// iOS 27.3 it sends the app to the background a moment later, which closes private playback.
    private func makeInactive() {
        let springboard = XCUIApplication(bundleIdentifier: "com.apple.springboard")
        springboard.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.999))
            .press(forDuration: 0.1, thenDragTo: springboard.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.5)),
                   withVelocity: .slow, thenHoldForDuration: 1)
    }

    func testLeavingTheAppKeepsNormalPlayback() {
        let app = launchWithVideo(page: "long")
        chooseRoute("This device or AirPlay", in: app)
        let player = app.navigationBars["Now Playing"]
        XCTAssertTrue(player.waitForExistence(timeout: 10))
        assertPlaybackAdvances(app)
        makeInactive()
        XCTAssertFalse(app.staticTexts["Private playback"].waitForExistence(timeout: 3), "Only private playback is covered")
        leaveAndReturn(app)
        XCTAssertTrue(player.waitForExistence(timeout: 20))
        tap(player.buttons["Done"])
        XCTAssertTrue(app.buttons["Now Playing · 1 queued"].waitForExistence(timeout: 10))
    }

    func testQueueDeduplicatesAndStopClearsPlayer() {
        let app = launchWithVideo()
        openMedia(app)
        tap(app.buttons["Add to Queue"].firstMatch)
        let queued = app.buttons["In Queue"].firstMatch
        XCTAssertTrue(queued.waitForExistence(timeout: 10))
        // The same video cannot be added twice.
        XCTAssertFalse(queued.isEnabled)
        XCTAssertFalse(app.buttons["Add to Queue"].exists)
        attachScreenshot(app, "Queued video in Detected Media")
        tap(app.buttons["Done"])
        let queue = app.buttons["Now Playing · 1 queued"]
        let player = app.navigationBars["Now Playing"]
        tap(queue)
        XCTAssertTrue(player.waitForExistence(timeout: 10))
        // Done only closes the player. The queue stays and opens it again.
        // Checked before playing, because the short fixture leaves the queue when it ends.
        tap(player.buttons["Done"])
        XCTAssertTrue(player.waitForNonExistence(timeout: 10))
        tap(queue)
        XCTAssertTrue(app.staticTexts.matching(NSPredicate(format: "label ==[c] 'Queue (1)'")).firstMatch.waitForExistence(timeout: 10))
        tap(app.buttons["Play queue"])
        // Scoped to the player, because the browser's own bar has a Stop button while a page loads.
        tap(player.buttons["Stop"])
        XCTAssertTrue(player.waitForNonExistence(timeout: 10))
        XCTAssertFalse(queue.exists)
        openMedia(app)
        XCTAssertTrue(app.buttons["Add to Queue"].firstMatch.waitForExistence(timeout: 10))
        XCTAssertFalse(app.buttons["In Queue"].exists)
    }

    func testFinishedVideoCanBeQueuedAgain() {
        let app = launchWithVideo()
        openMedia(app)
        tap(app.buttons["Add to Queue"].firstMatch)
        tap(app.buttons["Done"])
        tap(app.buttons["Now Playing · 1 queued"])
        tap(app.buttons["Play queue"])
        // The fixture is eight seconds long and leaves the queue when it ends.
        XCTAssertTrue(app.staticTexts["No videos queued"].waitForExistence(timeout: 90))
        tap(app.navigationBars["Now Playing"].buttons["Done"])
        openMedia(app)
        XCTAssertTrue(app.buttons["Add to Queue"].firstMatch.waitForExistence(timeout: 10))
    }

    func testQueueMarksTheCurrentVideoAndRemovingOneBringsAddBack() {
        let app = launchWithExpiredQueue()
        tap(app.buttons["Now Playing · 2 queued"])
        let rows = app.descendants(matching: .any).matching(identifier: "queueRow")
        XCTAssertTrue(rows.element(boundBy: 1).waitForExistence(timeout: 10))
        XCTAssertEqual(rows.count, 2)
        XCTAssertTrue(rows.element(boundBy: 0).isSelected)
        XCTAssertTrue(rows.element(boundBy: 0).label.hasPrefix("Up next"))
        XCTAssertFalse(rows.element(boundBy: 1).isSelected)
        attachScreenshot(app, "Queue with its first video marked")
        rows.element(boundBy: 1).swipeLeft()
        tap(app.buttons.matching(NSPredicate(format: "label BEGINSWITH 'Remove'")).firstMatch)
        XCTAssertTrue(rows.element(boundBy: 1).waitForNonExistence(timeout: 10))
        tap(app.navigationBars["Now Playing"].buttons["Done"])
        openMedia(app)
        XCTAssertTrue(app.buttons["Add to Queue"].waitForExistence(timeout: 10))
        XCTAssertEqual(app.buttons.matching(identifier: "Add to Queue").count, 1)
        XCTAssertEqual(app.buttons.matching(identifier: "In Queue").count, 1)
    }

    /// Queues an expired signed link followed by a working video. Each launch needs its own run ID,
    /// because the fixture page renews the link from its second load on.
    private func launchWithExpiredQueue() -> XCUIApplication {
        let app = launchWithVideo(page: "signed?run=\(UUID().uuidString)")
        XCTAssertTrue(app.buttons["Media: 2"].waitForExistence(timeout: 30))
        openMedia(app)
        // Each tap renames its button, so the next one to add is always the first.
        let queued = app.buttons.matching(identifier: "In Queue")
        for index in 0..<2 {
            tap(app.buttons.matching(identifier: "Add to Queue").firstMatch)
            XCTAssertTrue(queued.element(boundBy: index).waitForExistence(timeout: 10))
        }
        tap(app.buttons["Done"])
        let nowPlaying = app.buttons["Now Playing · 2 queued"]
        XCTAssertTrue(nowPlaying.waitForExistence(timeout: 10))
        XCTAssertLessThanOrEqual(nowPlaying.frame.maxY, app.buttons["Media: 2"].frame.minY, "Now Playing must not cover the toolbar")
        return app
    }

    private func findExpiredSourceOnPageAgain(_ app: XCUIApplication) {
        tap(app.buttons["Now Playing · 2 queued"])
        tap(app.buttons["Play queue"])
        let warning = app.descendants(matching: .any)
            .matching(NSPredicate(format: "label BEGINSWITH 'Playback warning:' AND label CONTAINS 'link has expired'")).firstMatch
        XCTAssertTrue(warning.waitForExistence(timeout: 60))
        let attachment = XCTAttachment(screenshot: app.screenshot())
        attachment.name = "Expired link recovery"
        attachment.lifetime = .keepAlways
        add(attachment)
        tap(app.buttons["Find on page again"])
        XCTAssertTrue(app.navigationBars["Now Playing"].waitForNonExistence(timeout: 10))
        XCTAssertTrue(app.webViews.staticTexts["Renewed link"].waitForExistence(timeout: 60))
        XCTAssertTrue(app.buttons["Media: 2"].waitForExistence(timeout: 30))
    }

    func testExpiredSourceIsFoundAgainAndKeepsTheQueue() {
        let app = launchWithExpiredQueue()
        findExpiredSourceOnPageAgain(app)
        chooseRoute("This device or AirPlay", in: app)
        XCTAssertTrue(app.navigationBars["Now Playing"].waitForExistence(timeout: 10))
        // The renewed two-minute video takes the expired item's place, so the next video is still queued.
        XCTAssertTrue(app.staticTexts.matching(NSPredicate(format: "label ==[c] 'Queue (2)'")).firstMatch.waitForExistence(timeout: 10))
        XCTAssertFalse(app.buttons["Find on page again"].waitForExistence(timeout: 5))
    }

    func testFindingASourceAgainReusesABlankTabAfterItsPageWasClosed() {
        let app = launchWithExpiredQueue()
        tap(app.buttons["Tabs"])
        // Closing the last tab opens a blank one and closes the panel.
        tap(app.buttons["Close"])
        XCTAssertTrue(app.staticTexts["Browse to find video"].waitForExistence(timeout: 10))
        findExpiredSourceOnPageAgain(app)
        tap(app.buttons["Tabs"])
        XCTAssertTrue(app.staticTexts.matching(NSPredicate(format: "label ==[c] 'Open Tabs (1)'")).firstMatch.waitForExistence(timeout: 10))
    }

    func testPrivateTabIsLabeledAndCanClose() {
        let app = launchWithVideo()
        openNewPrivateTab(app)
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

    /// Pro Max phones are compact in portrait and regular in landscape, so this swaps sheet and inspector.
    func testPanelSurvivesRotationAndStillCloses() {
        addTeardownBlock { @MainActor in XCUIDevice.shared.orientation = .portrait }
        let app = launchWithVideo()
        chooseRoute("OpenScreen TV receiver", in: app)
        let panel = app.navigationBars["Native Apple TV"]
        XCTAssertTrue(panel.waitForExistence(timeout: 10))
        for (orientation, name) in [(UIDeviceOrientation.landscapeLeft, "landscape"), (.portrait, "portrait"), (.landscapeLeft, "landscape again")] {
            XCUIDevice.shared.orientation = orientation
            // Let the old presentation finish closing, so its panel is not mistaken for the new one.
            RunLoop.current.run(until: Date().addingTimeInterval(2))
            XCTAssertTrue(panel.waitForExistence(timeout: 10), "Panel closed on rotation to \(name)")
            assertPanelLayout(panel, in: app, name)
        }
        tap(panel.buttons["Done"])
        XCTAssertTrue(panel.waitForNonExistence(timeout: 10))

        // A closed panel stays closed after the layout changes again.
        XCUIDevice.shared.orientation = .portrait
        XCTAssertFalse(panel.waitForExistence(timeout: 3))
    }

    func testPanelCarriedThroughRotationCanBeSwipedAway() {
        addTeardownBlock { @MainActor in XCUIDevice.shared.orientation = .portrait }
        let app = launchWithVideo()
        tap(app.buttons["Tabs"])
        let tabs = app.navigationBars["Tabs"]
        XCTAssertTrue(tabs.waitForExistence(timeout: 10))
        for orientation in [UIDeviceOrientation.landscapeLeft, .portrait] {
            XCUIDevice.shared.orientation = orientation
            // Let the old presentation finish closing, so its panel is not mistaken for the new one.
            RunLoop.current.run(until: Date().addingTimeInterval(2))
            XCTAssertTrue(tabs.waitForExistence(timeout: 10))
            assertPanelLayout(tabs, in: app, "\(orientation)")
        }
        // A synthetic drag sometimes springs back, so let the sheet settle before trying again.
        for _ in 0..<3 where tabs.exists {
            tabs.coordinate(withNormalizedOffset: CGVector(dx: 0.25, dy: 0.5))
                .press(forDuration: 0.05, thenDragTo: app.coordinate(withNormalizedOffset: CGVector(dx: 0.25, dy: 0.98)))
            if tabs.waitForNonExistence(timeout: 3) { break }
        }
        XCTAssertTrue(tabs.waitForNonExistence(timeout: 10))
        // A swipe closes the panel for good, and its button opens it again.
        XCTAssertFalse(tabs.waitForExistence(timeout: 3))
        tap(app.buttons["Tabs"])
        XCTAssertTrue(tabs.waitForExistence(timeout: 10))
    }

    private func assertAddressBarIsInNavigationBar(_ app: XCUIApplication, _ orientation: String) {
        let bar = app.navigationBars["OpenScreen"]
        XCTAssertTrue(bar.waitForExistence(timeout: 10), orientation)
        for (name, control) in [
            ("address field", bar.textFields["Website address"]),
            ("site menu", bar.buttons["Protection on"].firstMatch),
            ("Reload", bar.buttons["Reload"].firstMatch)
        ] {
            XCTAssertTrue(control.waitForExistence(timeout: 30), "\(name) is not in the navigation bar in \(orientation)")
            XCTAssertGreaterThan(control.frame.width, 0, "\(name) has no width in \(orientation)")
            XCTAssertTrue(app.frame.contains(control.frame), "\(name) is off screen in \(orientation): \(control.frame)")
        }
        let page = app.webViews.firstMatch
        XCTAssertTrue(page.waitForExistence(timeout: 10), orientation)
        XCTAssertGreaterThanOrEqual(page.frame.minY, bar.frame.maxY - 1, "The page starts under the navigation bar in \(orientation)")
    }

    func testAddressBarStaysInNavigationBarAbovePageAfterRotation() {
        addTeardownBlock { @MainActor in XCUIDevice.shared.orientation = .portrait }
        let app = launchWithVideo()
        assertAddressBarIsInNavigationBar(app, "portrait")
        XCUIDevice.shared.orientation = .landscapeLeft
        let deadline = Date().addingTimeInterval(20)
        while app.frame.width <= app.frame.height, Date() < deadline {
            RunLoop.current.run(until: Date().addingTimeInterval(0.2))
        }
        XCTAssertGreaterThan(app.frame.width, app.frame.height, "The app did not rotate")
        assertAddressBarIsInNavigationBar(app, "landscape")
    }

    func testAddressFieldHasRoomForAnAddress() {
        let app = launchWithVideo()
        assertAddressFieldHasRoom(app, "normal tab")
        openNewPrivateTab(app)
        XCTAssertTrue(app.navigationBars["Private Browser"].waitForExistence(timeout: 10), "Private Browser nav bar did not appear")
        openAddress("http://127.0.0.1:8765/dynamic", in: app)
        XCTAssertTrue(
            app.buttons.matching(NSPredicate(format: "label BEGINSWITH 'Media:' AND label != 'Media: 0'"))
                .firstMatch.waitForExistence(timeout: 150),
            "Media not discovered on /dynamic in private tab; address=\(String(describing: app.textFields["Website address"].value))"
        )
        assertAddressFieldHasRoom(app, "private tab")
    }

    private func assertAddressFieldHasRoom(_ app: XCUIApplication, _ tab: String) {
        let bar = app.descendants(matching: .any)["addressBar"].firstMatch
        XCTAssertTrue(bar.waitForExistence(timeout: 10), tab)
        let reload = bar.buttons["Reload"]
        XCTAssertTrue(reload.waitForExistence(timeout: 30), tab)
        let widths = "\(tab): screen \(app.frame.width), field \(bar.frame.width), text \(bar.textFields["Website address"].frame.width)"
        let measured = XCTAttachment(string: widths)
        measured.name = "Address field widths"
        measured.lifetime = .keepAlways
        add(measured)
        attachScreenshot(app, "Address field, \(tab)")
        XCTAssertGreaterThanOrEqual(bar.frame.width, 200, widths)
        XCTAssertGreaterThanOrEqual(bar.textFields["Website address"].frame.width, 100, widths)
        XCTAssertTrue(app.frame.contains(bar.frame), widths)
    }

    func testTypingAnAddressSurvivesAPageThatFinishesLoading() {
        let app = launchWithVideo()
        let field = app.textFields["Website address"]
        openAddressReplacingText("http://127.0.0.1:8765/slow", in: app)
        tap(field)
        tap(app.buttons["Clear address"])
        field.typeText("example.org")
        let slowPage = app.buttons["Media: 2"]
        XCTAssertFalse(slowPage.exists, "The slow page arrived before the address was typed")
        XCTAssertTrue(slowPage.waitForExistence(timeout: 60))
        // The page reports its videos just before it finishes.
        RunLoop.current.run(until: Date().addingTimeInterval(3))
        XCTAssertEqual(field.value as? String, "example.org")
    }

    func testStopShowsTheAddressOfThePageOnScreen() {
        let app = launchWithVideo()
        let field = app.textFields["Website address"]
        let stop = app.navigationBars.buttons["Stop"]
        let reload = app.navigationBars.buttons["Reload"]
        func waitForAddress(_ address: String) {
            let shown = XCTNSPredicateExpectation(predicate: NSPredicate(format: "value == %@", address), object: field)
            XCTAssertEqual(XCTWaiter.wait(for: [shown], timeout: 30), .completed, "\(field.value ?? "") is not \(address)")
        }

        // The typed address redirects to a page that appears but never finishes.
        let unfinished = "http://127.0.0.1:8765/unfinished"
        openAddressReplacingText("http://127.0.0.1:8765/unfinished-redirect", in: app)
        XCTAssertTrue(app.webViews.staticTexts["Unfinished page"].waitForExistence(timeout: 60))
        tap(stop)
        XCTAssertTrue(reload.waitForExistence(timeout: 10))
        waitForAddress(unfinished)

        // This page takes 15 seconds to answer, so the unfinished one is still showing.
        openAddressReplacingText("http://127.0.0.1:8765/slow", in: app)
        tap(stop)
        XCTAssertTrue(reload.waitForExistence(timeout: 10))
        waitForAddress(unfinished)
        XCTAssertTrue(app.webViews.staticTexts["Unfinished page"].exists)
        attachScreenshot(app, "Address after Stop")
    }

    private func openAddressReplacingText(_ address: String, in app: XCUIApplication) {
        tap(app.textFields["Website address"])
        tap(app.buttons["Clear address"])
        app.textFields["Website address"].typeText(address + "\n")
    }

    func testURLBarValidationNavigationAndProtectionToggle() {
        continueAfterFailure = false
        let app = XCUIApplication()
        app.launch()
        XCTAssertTrue(app.staticTexts["Browse to find video"].waitForExistence(timeout: 15))

        let addressField = app.textFields["Website address"]
        XCTAssertTrue(addressField.waitForExistence(timeout: 10))
        addressField.tap()
        addressField.typeText("cat videos\n")
        XCTAssertTrue(app.staticTexts["Enter a website address, such as example.com."].waitForExistence(timeout: 5))
        XCTAssertEqual(addressField.value as? String, "cat videos")

        addressField.tap()
        tap(app.buttons["Clear address"])
        addressField.tap()
        addressField.typeText("javascript:alert(1)\n")
        XCTAssertTrue(app.staticTexts["Enter a valid HTTP or HTTPS address."].waitForExistence(timeout: 5))

        // Parses as a URL, so this one reaches the scheme check rather than failing to parse.
        addressField.tap()
        tap(app.buttons["Clear address"])
        addressField.tap()
        addressField.typeText("ftp://example.org/video.mp4\n")
        XCTAssertTrue(app.staticTexts["Enter a valid HTTP or HTTPS address."].waitForExistence(timeout: 5))

        addressField.tap()
        tap(app.buttons["Clear address"])
        addressField.tap()
        addressField.typeText("http://127.0.0.1:8765/hls\n")

        XCTAssertTrue(app.staticTexts["Browse to find video"].waitForNonExistence(timeout: 10))
        let media = app.buttons.matching(NSPredicate(format: "label BEGINSWITH 'Media:' AND label != 'Media: 0'")).firstMatch
        // WebKit's first page load on a freshly booted CI simulator can take over a minute.
        XCTAssertTrue(media.waitForExistence(timeout: 150))

        XCTAssertTrue(app.buttons["Protection on"].firstMatch.waitForExistence(timeout: 15))
        app.buttons["Protection on"].firstMatch.tap()
        tap(app.buttons["Reload with protection off for this site"])
        XCTAssertTrue(app.buttons["Protection off"].firstMatch.waitForExistence(timeout: 10))

        app.buttons["Protection off"].firstMatch.tap()
        tap(app.buttons["Restore protection for this site"])
        XCTAssertTrue(app.buttons["Protection on"].firstMatch.waitForExistence(timeout: 10))
    }

    private func libraryDiagnostics(_ app: XCUIApplication, step: String) -> String {
        let navTitles = app.navigationBars.allElementsBoundByIndex.map {
            $0.identifier.isEmpty ? $0.label : $0.identifier
        }
        let buttons = app.buttons.allElementsBoundByIndex.prefix(30).map(\.label).filter { !$0.isEmpty }
        let staticTexts = app.staticTexts.allElementsBoundByIndex.prefix(30).map(\.label).filter { !$0.isEmpty }
        let libraryNav = app.navigationBars["Library"]
        let bookmarkButton = app.buttons["Bookmark Current Page"]
        let clearHistoryButton = app.buttons["Clear History"]
        return """
        [\(step)]
        navBars=\(navTitles)
        librarySheetOpen=\(libraryNav.exists) bookmarkExists=\(bookmarkButton.exists) bookmarkEnabled=\(bookmarkButton.exists ? bookmarkButton.isEnabled : false) clearHistoryExists=\(clearHistoryButton.exists)
        buttons=\(buttons)
        staticTexts=\(staticTexts)
        """
    }

    private func openLibrary(_ app: XCUIApplication, step: String) {
        let library = app.buttons["Library"]
        XCTAssertTrue(library.waitForExistence(timeout: 10), libraryDiagnostics(app, step: "\(step): wait for Library button"))
        // iOS 26 bottom-bar toolbar items can report an invalid XCTest activation point even when visible.
        library.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.5)).tap()
        if !app.navigationBars["Library"].waitForExistence(timeout: 10) {
            library.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.5)).tap()
            XCTAssertTrue(
                app.navigationBars["Library"].waitForExistence(timeout: 10),
                libraryDiagnostics(app, step: "\(step): wait for Library navigation bar after retry")
            )
        }
    }

    func testLibraryBookmarksHistoryOpenAndClear() {
        // The launch-argument defaults domain hides records saved by earlier runs.
        let app = launchWithVideo(["-browser.bookmarks", "", "-browser.history", ""])
        openLibrary(app, step: "open Library initially")

        let historyEntry = app.buttons.matching(NSPredicate(format: "label CONTAINS 'OpenScreen test cinema'")).firstMatch
        XCTAssertTrue(
            historyEntry.waitForExistence(timeout: 20),
            libraryDiagnostics(app, step: "wait for initial history entry 'OpenScreen test cinema'")
        )

        XCTAssertTrue(
            app.staticTexts["No bookmarks yet"].exists,
            libraryDiagnostics(app, step: "verify 'No bookmarks yet' placeholder")
        )
        let bookmarkButton = app.buttons["Bookmark Current Page"]
        XCTAssertTrue(
            bookmarkButton.waitForExistence(timeout: 10),
            libraryDiagnostics(app, step: "wait for 'Bookmark Current Page' button")
        )
        XCTAssertTrue(
            bookmarkButton.isEnabled,
            libraryDiagnostics(app, step: "verify 'Bookmark Current Page' button is enabled")
        )
        bookmarkButton.tap()

        XCTAssertTrue(
            app.staticTexts["No bookmarks yet"].waitForNonExistence(timeout: 5),
            libraryDiagnostics(app, step: "wait for 'No bookmarks yet' to disappear after bookmarking")
        )
        let matchingEntries = app.buttons.matching(NSPredicate(format: "label CONTAINS 'OpenScreen test cinema'"))
        let bothEntries = XCTNSPredicateExpectation(predicate: NSPredicate(format: "count >= 2"), object: matchingEntries)
        XCTAssertEqual(
            XCTWaiter.wait(for: [bothEntries], timeout: 5),
            .completed,
            libraryDiagnostics(app, step: "wait for both bookmark and history rows matching 'OpenScreen test cinema'")
        )

        XCTAssertTrue(
            matchingEntries.firstMatch.waitForExistence(timeout: 5),
            libraryDiagnostics(app, step: "wait for first 'OpenScreen test cinema' row to tap")
        )
        matchingEntries.firstMatch.tap()
        XCTAssertTrue(
            app.navigationBars["Library"].waitForNonExistence(timeout: 5),
            libraryDiagnostics(app, step: "wait for Library sheet to dismiss after opening entry")
        )

        openLibrary(app, step: "reopen Library to clear history")
        let clearHistory = app.buttons["Clear History"]
        XCTAssertTrue(
            clearHistory.waitForExistence(timeout: 10),
            libraryDiagnostics(app, step: "wait for 'Clear History' button")
        )
        let savedRows = matchingEntries.count
        clearHistory.tap()
        let confirm = app.buttons["Delete History"]
        XCTAssertTrue(confirm.waitForExistence(timeout: 10), libraryDiagnostics(app, step: "wait for the clear history question"))
        XCTAssertTrue(app.staticTexts.matching(NSPredicate(format: "label CONTAINS 'Your bookmarks stay'")).firstMatch.exists)
        attachScreenshot(app, "Clear history question")
        // Newer systems show the question beside its list, where a tap outside is the way to cancel.
        let cancel = app.buttons["Cancel"]
        if cancel.exists { cancel.tap() } else { app.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.9)).tap() }
        XCTAssertTrue(confirm.waitForNonExistence(timeout: 10))
        XCTAssertEqual(matchingEntries.count, savedRows, libraryDiagnostics(app, step: "verify Cancel keeps every history row"))
        tap(clearHistory)
        tap(confirm)

        XCTAssertTrue(
            app.staticTexts["No recent history"].waitForExistence(timeout: 5),
            libraryDiagnostics(app, step: "wait for 'No recent history' after clearing history")
        )
        XCTAssertFalse(
            app.staticTexts["No bookmarks yet"].exists,
            libraryDiagnostics(app, step: "verify bookmark remains after clearing history")
        )
        let doneButton = app.buttons["Done"]
        XCTAssertTrue(
            doneButton.waitForExistence(timeout: 10),
            libraryDiagnostics(app, step: "wait for 'Done' button")
        )
        doneButton.tap()
        XCTAssertTrue(
            app.navigationBars["Library"].waitForNonExistence(timeout: 5),
            libraryDiagnostics(app, step: "wait for Library sheet to dismiss after Done")
        )
    }

}
