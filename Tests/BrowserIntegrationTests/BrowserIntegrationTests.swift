import XCTest
import WebKit
import UIKit
@testable import OpenScreen

@MainActor
final class BrowserIntegrationTests: XCTestCase {
    func testBundledProtectionCompiles() async throws {
        let first = BrowserTab(isPrivate: true)
        let second = BrowserTab(isPrivate: true)
        defer { first.close(); second.close() }
        try await requireProtection(first)
        try await requireProtection(second)
        XCTAssertTrue(first.protectionReady)
        XCTAssertTrue(second.protectionReady)
        XCTAssertNil(first.protectionError)
        XCTAssertNil(second.protectionError)
    }

    func testElementHidingScriptSubstitutesTokensAndFreshSessionKeys() throws {
        BrowserElementHiding.prewarm()
        let emptyFirst = try XCTUnwrap(BrowserElementHiding.script(unprotectedDomains: []))
        let emptySecond = try XCTUnwrap(BrowserElementHiding.script(unprotectedDomains: []))
        XCTAssertFalse(emptyFirst.contains("$CONTENT_SCOPE$"))
        XCTAssertFalse(emptyFirst.contains("$USER_UNPROTECTED_DOMAINS$"))
        XCTAssertFalse(emptyFirst.contains("$USER_PREFERENCES$"))
        XCTAssertNotEqual(emptyFirst, emptySecond, "Each tab injection must receive a unique sessionKey")

        let custom = try XCTUnwrap(BrowserElementHiding.script(unprotectedDomains: ["zeta.example", "alpha.example"]))
        XCTAssertFalse(custom.contains("$USER_UNPROTECTED_DOMAINS$"))
        XCTAssertTrue(custom.contains(#"["alpha.example","zeta.example"]"#))
    }

    func testIndependentPrivateStoresAndNoHistoryPersistence() async throws {
        let suite = "BrowserTests-" + UUID().uuidString
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        let library = BrowserLibrary(defaults: defaults)
        let first = BrowserTab(isPrivate: true)
        let second = BrowserTab(isPrivate: true)
        defer { first.close(); second.close() }
        XCTAssertFalse(first.webView.configuration.websiteDataStore.isPersistent)
        XCTAssertFalse(second.webView.configuration.websiteDataStore.isPersistent)
        XCTAssertFalse(first.webView.configuration.websiteDataStore === second.webView.configuration.websiteDataStore)
        try await requireProtection(first)
        first.load(try XCTUnwrap(URL(string: "http://127.0.0.1:8765/")))
        try await waitUntil { first.title == "OpenScreen test cinema" }
        library.visited(first)
        library.bookmark(first)
        XCTAssertTrue(library.history.isEmpty)
        XCTAssertTrue(library.bookmarks.isEmpty)
        XCTAssertNil(defaults.object(forKey: "browser.history"))
    }

    func testSavedAddressesRemoveQueryCredentials() throws {
        let url = try XCTUnwrap(URL(string: "https://example.com/video?token=secret#fragment"))
        let record = try XCTUnwrap(BrowserRecord(url: url, title: "Example"))
        XCTAssertEqual(record.url.absoluteString, "https://example.com/video")
        XCTAssertNil(BrowserRecord(url: try XCTUnwrap(URL(string: "https://user:secret@example.com/video")), title: "Example"))
    }

    func testYouTubeVideosStayDistinctInBookmarksAndHistory() throws {
        let suite = "BrowserQueryTests-" + UUID().uuidString
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        let a = try XCTUnwrap(URL(string: "https://www.youtube.com/watch?v=AAAAAAAAAAA&si=tok&t=5#x"))
        let b = try XCTUnwrap(URL(string: "https://www.youtube.com/watch?v=BBBBBBBBBBB"))
        let library = BrowserLibrary(defaults: defaults)
        library.bookmark(url: a, title: "A")
        library.bookmark(url: b, title: "B")
        library.bookmark(url: a, title: "A again")
        XCTAssertEqual(library.bookmarks.map(\.url.absoluteString), [
            "https://www.youtube.com/watch?v=AAAAAAAAAAA",
            "https://www.youtube.com/watch?v=BBBBBBBBBBB"
        ])
        library.visited(url: a, title: "")
        library.visited(url: b, title: "")
        library.fillMissingTitle("A title", for: a)
        XCTAssertEqual(library.history.map(\.title), ["", "A title"])
        let reloaded = BrowserLibrary(defaults: defaults)
        let expected = ["https://www.youtube.com/watch?v=AAAAAAAAAAA", "https://www.youtube.com/watch?v=BBBBBBBBBBB"]
        XCTAssertEqual(reloaded.bookmarks.map(\.url.absoluteString), expected)
        XCTAssertEqual(reloaded.history.map(\.url.absoluteString), expected.reversed())
    }

    func testPersistedStrippedAndUnsafeRecordsDecodeSafely() throws {
        let suite = "BrowserLegacyTests-" + UUID().uuidString
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        let json = """
        [{"id":"\(UUID().uuidString)","url":"https://www.youtube.com/watch","title":"Old"},
         {"id":"\(UUID().uuidString)","url":"https://example.com/x?v=1&token=s#f","title":"Leaky"},
         {"id":"\(UUID().uuidString)","url":"https://www.youtube.com/watch?v=a%26token%3Ds","title":"Evil"},
         {"id":"\(UUID().uuidString)","url":"https://www.youtube.com/watch?v=abcdefghijk&token=s#f","title":"Mixed"}]
        """
        defaults.set(Data(json.utf8), forKey: "browser.bookmarks")
        let library = BrowserLibrary(defaults: defaults)
        XCTAssertEqual(library.bookmarks.map(\.url.absoluteString), [
            "https://www.youtube.com/watch",
            "https://example.com/x",
            "https://www.youtube.com/watch",
            "https://www.youtube.com/watch?v=abcdefghijk"
        ])
    }

    func testLibraryInsertionDeduplicationAndIndividualDeletionPersist() throws {
        let suite = "BrowserLibraryTests-" + UUID().uuidString
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }

        let firstURL = try XCTUnwrap(URL(string: "https://example.com/first?token=abc"))
        let secondURL = try XCTUnwrap(URL(string: "https://example.com/second"))
        let firstUpdatedURL = try XCTUnwrap(URL(string: "https://example.com/first#section"))

        let library = BrowserLibrary(defaults: defaults)
        library.bookmark(url: firstURL, title: "First")
        library.bookmark(url: secondURL, title: "Second")
        library.bookmark(url: firstUpdatedURL, title: "First Updated")
        XCTAssertEqual(library.bookmarks.map(\.url.absoluteString), [
            "https://example.com/first",
            "https://example.com/second"
        ])
        XCTAssertEqual(library.bookmarks.map(\.title), ["First Updated", "Second"])

        library.visited(url: firstURL, title: "First Visit")
        library.visited(url: secondURL, title: "Second Visit")
        library.visited(url: firstUpdatedURL, title: "First Revisited")
        XCTAssertEqual(library.history.map(\.url.absoluteString), [
            "https://example.com/first",
            "https://example.com/second"
        ])
        XCTAssertEqual(library.history.map(\.title), ["First Revisited", "Second Visit"])

        let unknownID = UUID()
        library.removeBookmark(id: unknownID)
        library.removeHistoryItem(id: unknownID)
        XCTAssertEqual(library.bookmarks.count, 2)
        XCTAssertEqual(library.history.count, 2)

        library.removeBookmark(id: library.bookmarks[0].id)
        library.removeHistoryItem(id: library.history[1].id)
        XCTAssertEqual(library.bookmarks.map(\.url.absoluteString), ["https://example.com/second"])
        XCTAssertEqual(library.history.map(\.url.absoluteString), ["https://example.com/first"])

        let reloaded = BrowserLibrary(defaults: defaults)
        XCTAssertEqual(reloaded.bookmarks.map(\.url.absoluteString), ["https://example.com/second"])
        XCTAssertEqual(reloaded.history.map(\.url.absoluteString), ["https://example.com/first"])
    }

    func testEveryBookmarkSurvivesRelaunchWhileHistoryIsLimited() throws {
        let suite = "BrowserLibraryTests-" + UUID().uuidString
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }

        let library = BrowserLibrary(defaults: defaults)
        for index in 0...200 {
            let url = try XCTUnwrap(URL(string: "https://example.com/\(index)"))
            library.bookmark(url: url, title: "Page \(index)")
            library.visited(url: url, title: "Page \(index)")
        }

        let relaunched = BrowserLibrary(defaults: defaults)
        // Any later save rewrites the stored list from what was loaded.
        relaunched.clearHistory()
        XCTAssertEqual(BrowserLibrary(defaults: defaults).bookmarks.map(\.title), library.bookmarks.map(\.title))
        XCTAssertEqual(library.bookmarks.count, 201)
        XCTAssertEqual(library.bookmarks.last?.title, "Page 0")
        XCTAssertEqual(library.history.count, 200)
        XCTAssertEqual(library.history.last?.title, "Page 1")
    }

    func testLateTitleCompletesHistoryWithoutOverwritingExistingTitles() throws {
        let suite = "BrowserLibraryTests-" + UUID().uuidString
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        let url = try XCTUnwrap(URL(string: "https://example.com/video?token=abc"))
        let library = BrowserLibrary(defaults: defaults)

        library.fillMissingTitle("Never visited", for: url)
        XCTAssertTrue(library.history.isEmpty)

        library.visited(url: url, title: "")
        library.fillMissingTitle("Late title", for: url)
        library.fillMissingTitle("Animated title", for: url)
        XCTAssertEqual(library.history.map(\.title), ["Late title"])
        XCTAssertEqual(BrowserLibrary(defaults: defaults).history.map(\.title), ["Late title"])
    }

    func testTitleSetAfterLoadReachesTheTab() async throws {
        let tab = BrowserTab(isPrivate: true)
        defer { tab.close() }
        var reported: [String] = []
        tab.onTitleChange = { reported.append($0.title) }
        try await requireProtection(tab)
        tab.load(try XCTUnwrap(URL(string: "http://127.0.0.1:8765/dynamic")))
        try await waitUntil { tab.title == "OpenScreen test cinema" && !tab.webView.isLoading }
        _ = try await tab.webView.evaluateJavaScript("document.title = 'Late title'; true")
        try await waitUntil { tab.title == "Late title" }
        XCTAssertEqual(reported.last, "Late title")
    }

    func testLateTitleCompletesSavedVisitExceptInPrivateTabs() async throws {
        let url = try XCTUnwrap(URL(string: "http://127.0.0.1:8765/dynamic"))
        for isPrivate in [false, true] {
            let suite = "BrowserLibraryTests-" + UUID().uuidString
            let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
            defer { defaults.removePersistentDomain(forName: suite) }
            let library = BrowserLibrary(defaults: defaults)
            let tab = BrowserTab(isPrivate: isPrivate)
            defer { tab.close() }
            try await requireProtection(tab)
            tab.load(url)
            try await waitUntil { tab.visitedURL == url && !tab.webView.isLoading }

            // Reproduce a visit that WebKit reported before it had the title.
            library.visited(url: url, title: "")
            tab.onTitleChange = { library.titleChanged($0) }
            _ = try await tab.webView.evaluateJavaScript("document.title = 'Late title'; true")
            try await waitUntil { tab.title == "Late title" }
            XCTAssertEqual(library.history.map(\.title), [isPrivate ? "" : "Late title"])
        }
    }

    func testRealWebKitDynamicAndEmbeddedDiscovery() async throws {
        let tab = BrowserTab(isPrivate: true)
        defer { tab.close() }
        try await requireProtection(tab)
        tab.load(try XCTUnwrap(URL(string: "http://127.0.0.1:8765/discovery")))
        do {
            try await waitUntil {
                tab.candidates.contains { $0.url.query == "dynamic=1" } &&
                tab.candidates.contains { $0.url.path == "/media/master.m3u8" } &&
                tab.candidates.filter { $0.url.query == "token=one" || $0.url.query == "token=two" }.count == 2
            }
        } catch {
            let frameState = try? await tab.webView.evaluateJavaScript("JSON.stringify({document:document.readyState,frame:document.querySelector('iframe')?.contentDocument?.readyState,frameVideos:document.querySelector('iframe')?.contentDocument?.querySelectorAll('video').length})")
            XCTFail("Discovery fixture state: \(frameState as? String ?? "unavailable"); signed variants: \(tab.candidates.filter { $0.url.query == "token=one" || $0.url.query == "token=two" }.count), embedded: \(tab.candidates.contains { $0.url.path == "/media/master.m3u8" }), dynamic: \(tab.candidates.contains { $0.url.query == "dynamic=1" })")
            throw error
        }
        XCTAssertTrue(tab.candidates.contains { $0.url.path == "/media/master.m3u8" })
        XCTAssertTrue(tab.candidates.contains { $0.url.query == "dynamic=1" })
        XCTAssertEqual(tab.candidates.filter { $0.url.query == "token=one" || $0.url.query == "token=two" }.count, 2)
        XCTAssertEqual(Set(tab.candidates.map(\.id)).count, tab.candidates.count)
        tab.close()
        XCTAssertTrue(tab.candidates.isEmpty)
    }

    func testCrossOriginFrameAndNavigationScope() async throws {
        let tab = BrowserTab(isPrivate: true)
        defer { tab.close() }
        try await requireProtection(tab)
        tab.load(try XCTUnwrap(URL(string: "http://127.0.0.1:8765/embedded")))
        try await waitUntil { tab.candidates.contains { $0.url.host == "localhost" && $0.url.path == "/media/master.m3u8" } }
        tab.load(try XCTUnwrap(URL(string: "http://127.0.0.1:8765/dynamic")))
        try await waitUntil { tab.candidates.contains { $0.url.query == "dynamic=1" } }
        XCTAssertFalse(tab.candidates.contains { $0.url.path == "/media/master.m3u8" })
    }

    func testSubtitlesStayWithTheVideoInTheirOwnFrame() async throws {
        let tab = BrowserTab(isPrivate: true)
        defer { tab.close() }
        try await requireProtection(tab)
        // `visitedURL` changes only with the new document. The web view's own URL changes before the old videos go.
        for late in ["", "tracks", "source"] {
            tab.load(try XCTUnwrap(URL(string: "http://127.0.0.1:8765/captioned?late=\(late)")))
            try await waitUntil { tab.visitedURL?.path == "/captioned" && tab.visitedURL?.query == "late=\(late)" && self.languages(tab, "/media/long.m3u8") == ["en", "es"] }

            tab.load(try XCTUnwrap(URL(string: "http://127.0.0.1:8765/captioned-frame?late=\(late)")))
            try await waitUntil {
                tab.visitedURL?.path == "/captioned-frame" && tab.visitedURL?.query == "late=\(late)" && self.languages(tab, "/media/long.m3u8") == ["en", "es"]
                    && self.languages(tab, "/media/long.m3u8?plain=1") != nil
            }
            XCTAssertEqual(languages(tab, "/media/long.m3u8?plain=1"), [], late)

            // One source in two frames is one row, with the tracks of both.
            tab.load(try XCTUnwrap(URL(string: "http://127.0.0.1:8765/captioned-frame?same&late=\(late)")))
            try await waitUntil {
                tab.visitedURL?.query == "same&late=\(late)" && self.languages(tab, "/media/long.m3u8") == ["en", "es"]
            }
            XCTAssertEqual(tab.candidates.count, 1, late)
        }
    }

    func testAbandonedAddressEditShowsThePageThatArrivedMeanwhile() async throws {
        let tab = BrowserTab(isPrivate: true)
        defer { tab.close() }
        try await requireProtection(tab)
        tab.isEditingAddress = true
        tab.address = "example.org"
        let page = "http://127.0.0.1:8765/dynamic"
        tab.load(try XCTUnwrap(URL(string: page)))
        try await waitUntil { tab.visitedURL?.path == "/dynamic" }
        XCTAssertEqual(tab.address, "example.org")
        tab.endAddressEditing()
        XCTAssertEqual(tab.address, page)

        // Nothing arrived during this edit, so the text stays.
        tab.isEditingAddress = true
        tab.address = "cat videos"
        tab.endAddressEditing()
        XCTAssertEqual(tab.address, "cat videos")
    }

    func testStoppingAPageNamesThePageThatIsShowing() async throws {
        let tab = BrowserTab(isPrivate: true)
        defer { tab.close() }
        try await requireProtection(tab)
        let first = "http://127.0.0.1:8765/dynamic"
        tab.load(try XCTUnwrap(URL(string: first)))
        try await waitUntil { tab.visitedURL?.path == "/dynamic" && !tab.isLoading }

        // This page has not answered yet, so the first one is still showing.
        tab.address = "http://127.0.0.1:8765/slow"
        tab.loadAddress()
        try await waitUntil { tab.isLoading }
        tab.stopLoading()
        try await waitUntil { tab.address == first }

        // This page is showing, but never finishes.
        let unfinished = "http://127.0.0.1:8765/unfinished"
        tab.load(try XCTUnwrap(URL(string: unfinished)))
        try await waitUntil { tab.pageTitle == "Unfinished page" }
        XCTAssertTrue(tab.isLoading)
        tab.stopLoading()
        try await waitUntil { !tab.isLoading }
        XCTAssertEqual(tab.address, unfinished)
        XCTAssertNil(tab.errorMessage)
    }

    func testStopKeepsAnAddressThatIsBeingTyped() async throws {
        let tab = BrowserTab(isPrivate: true)
        defer { tab.close() }
        try await requireProtection(tab)
        let first = "http://127.0.0.1:8765/dynamic"
        tab.load(try XCTUnwrap(URL(string: first)))
        try await waitUntil { tab.visitedURL?.path == "/dynamic" && !tab.isLoading }
        tab.load(try XCTUnwrap(URL(string: "http://127.0.0.1:8765/slow")))
        try await waitUntil { tab.isLoading }
        tab.isEditingAddress = true
        tab.address = "example.org"
        tab.stopLoading()
        try await waitUntil { !tab.isLoading }
        try await Task.sleep(for: .milliseconds(500))
        XCTAssertEqual(tab.address, "example.org")
        tab.endAddressEditing()
        XCTAssertEqual(tab.address, first)
    }

    /// Nil until the source is discovered.
    private func languages(_ tab: BrowserTab, _ address: String) -> [String]? {
        tab.candidates.first { $0.url.absoluteString.hasSuffix(address) }?.subtitles.map(\.language)
    }

    func testDesktopModeSurvivesReloadAndUnsupportedNavigationIsCancelled() async throws {
        let tab = BrowserTab(isPrivate: true)
        defer { tab.close() }
        try await requireProtection(tab)
        tab.desktop = true
        tab.load(try XCTUnwrap(URL(string: "http://127.0.0.1:8765/")))
        try await waitUntil { tab.title == "OpenScreen test cinema" }
        let agent = try await tab.webView.evaluateJavaScript("navigator.userAgent") as? String
        XCTAssertTrue(agent?.contains("Macintosh") == true, "Desktop policy must actually be invoked by WebKit")
        tab.webView.reload()
        try await waitUntil { !tab.webView.isLoading }
        let reloadedAgent = try await tab.webView.evaluateJavaScript("navigator.userAgent") as? String
        XCTAssertEqual(agent, reloadedAgent)
        _ = try await tab.webView.evaluateJavaScript("location.href='openscreen-untrusted://external-action'")
        try await Task.sleep(for: .milliseconds(200))
        XCTAssertEqual(tab.webView.url?.scheme, "http")
    }

    func testWebKitCompilerBlocksFixtureResourceWithoutBreakingAuthorizedPlayer() async throws {
        let base = try XCTUnwrap(URL(string: "http://127.0.0.1:8765/"))
        // Establish the ad endpoint really works; a DNS/network failure is not blocking evidence.
        let (data, response) = try await URLSession.shared.data(from: base.appendingPathComponent("advertising/banner.js"))
        XCTAssertEqual((response as? HTTPURLResponse)?.statusCode, 200)
        XCTAssertTrue(String(decoding: data, as: UTF8.self).contains("fixtureAdvertisementLoaded"))
        let store = WKContentRuleListStore.default()!
        let rule = """
        [{"trigger":{"url-filter":".*/advertising/banner[.]js"},"action":{"type":"block"}}]
        """
        let compiledList = try await store.compileContentRuleList(forIdentifier: "fixture-test", encodedContentRuleList: rule)
        let list = try XCTUnwrap(compiledList)
        let config = WKWebViewConfiguration()
        config.websiteDataStore = .nonPersistent()
        config.userContentController.add(list)
        config.allowsInlineMediaPlayback = true
        config.mediaTypesRequiringUserActionForPlayback = []
        let web = WKWebView(frame: CGRect(x: 0, y: 0, width: 320, height: 480), configuration: config)
        let scene = try XCTUnwrap(UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }.first)
        let previousKeyWindow = scene.windows.first(where: \.isKeyWindow)
        let window = UIWindow(windowScene: scene)
        window.frame = CGRect(x: 0, y: 0, width: 320, height: 480)
        let controller = UIViewController()
        controller.view = web
        window.rootViewController = controller
        window.makeKeyAndVisible()
        defer {
            web.stopLoading()
            window.isHidden = true
            window.rootViewController = nil
            previousKeyWindow?.makeKey()
        }
        web.load(URLRequest(url: base))
        try await waitForFixturePlayer(web, adMustLoad: false)
        let blocked = try await web.evaluateJavaScript("typeof window.fixtureAdvertisementLoaded === 'undefined'")
        XCTAssertEqual(blocked as? Bool, true)
        config.userContentController.removeAllContentRuleLists()
        web.reload()
        try await waitForFixturePlayer(web, adMustLoad: true)
    }

    func testBackNavigationRestoresDiscoveryInCachedDocument() async throws {
        let tab = BrowserTab(isPrivate: true)
        defer { tab.close() }
        try await requireProtection(tab)
        tab.load(try XCTUnwrap(URL(string: "http://127.0.0.1:8765/dynamic")))
        try await waitWithDiagnostics("load /dynamic", tab: tab) {
            tab.candidates.contains { $0.url.query == "dynamic=1" } && !tab.webView.isLoading
        }
        tab.load(try XCTUnwrap(URL(string: "http://127.0.0.1:8765/hls")))
        try await waitWithDiagnostics("load /hls", tab: tab) {
            tab.candidates.contains { $0.url.path == "/media/master.m3u8" } && !tab.webView.isLoading && tab.webView.canGoBack
        }
        tab.webView.goBack()
        try await waitWithDiagnostics("goBack to /dynamic", tab: tab) {
            tab.webView.url?.path == "/dynamic" && !tab.webView.isLoading && tab.candidates.contains { $0.url.query == "dynamic=1" }
        }
        _ = try await tab.webView.evaluateJavaScript("(()=>{const media=document.createElement('video');media.src='http://127.0.0.1:8765/media/sample.mp4?afterback=1';document.body.append(media);return true})()")
        try await waitWithDiagnostics("afterback=1 discovery", tab: tab) {
            tab.candidates.contains { $0.url.query == "afterback=1" }
        }
        XCTAssertFalse(tab.candidates.contains { $0.url.path == "/media/master.m3u8" })
        XCTAssertTrue(tab.candidates.contains { $0.url.query == "dynamic=1" })
    }

    func testReplacedNavigationIsNotReportedAsAPageFailure() {
        XCTAssertTrue(BrowserTab.isCancellation(NSError(domain: NSURLErrorDomain, code: NSURLErrorCancelled)))
        XCTAssertFalse(BrowserTab.isCancellation(NSError(domain: NSURLErrorDomain, code: NSURLErrorTimedOut)))
        XCTAssertFalse(BrowserTab.isCancellation(NSError(domain: "WKErrorDomain", code: NSURLErrorCancelled)))
    }

    func testFailedNavigationKeepsSurvivingDocumentDiscovery() async throws {
        let tab = BrowserTab(isPrivate: true)
        defer { tab.close() }
        try await requireProtection(tab)
        tab.load(try XCTUnwrap(URL(string: "http://127.0.0.1:8765/dynamic")))
        try await waitUntil { tab.candidates.contains { $0.url.query == "dynamic=1" } }
        tab.load(try XCTUnwrap(URL(string: "http://127.0.0.1:54321/unavailable")))
        do { try await waitUntil { tab.errorMessage != nil } }
        catch {
            XCTFail("Failed-navigation fixture did not report failure; path: \(tab.webView.url?.path ?? "nil"), loading: \(tab.webView.isLoading)")
            throw error
        }
        _ = try await tab.webView.evaluateJavaScript("(()=>{const media=document.createElement('video');media.src='http://127.0.0.1:8765/media/sample.mp4?afterfailure=1';document.body.append(media);return true})()")
        do { try await waitUntil { tab.candidates.contains { $0.url.query == "afterfailure=1" } } }
        catch {
            let state = try? await tab.webView.evaluateJavaScript("JSON.stringify({path:location.pathname,scope:window.__openScreenDiscovery?.scope,videos:document.querySelectorAll('video').length})")
            XCTFail("Surviving fixture state: \(String(describing: state)); candidates: \(tab.candidates.map { $0.url.query ?? $0.url.path })")
            throw error
        }
        XCTAssertTrue(tab.candidates.contains { $0.url.query == "dynamic=1" })
    }

    func testProductionProtectionBlocksAndRecoversWithoutBreakingVideo() async throws {
        let tab = BrowserTab(isPrivate: true)
        defer { tab.close() }
        try await requireProtection(tab)
        let scene = try XCTUnwrap(UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }.first)
        let previous = scene.windows.first(where: \.isKeyWindow)
        let window = UIWindow(windowScene: scene)
        let controller = UIViewController()
        tab.webView.frame = CGRect(x: 0, y: 0, width: 320, height: 480)
        controller.view = tab.webView
        window.rootViewController = controller
        window.makeKeyAndVisible()
        defer { window.isHidden = true; window.rootViewController = nil; previous?.makeKey() }
        tab.load(try XCTUnwrap(URL(string: "http://127.0.0.1:8765/production-protection")))
        try await waitForFixturePlayer(tab.webView, adMustLoad: false)
        let blocked = try await tab.webView.evaluateJavaScript("typeof window.fixtureAdvertisementLoaded === 'undefined'")
        XCTAssertEqual(blocked as? Bool, true, "The actual bundled maintained filter must block the owned fixture script")
        tab.toggleProtection()
        try await waitForFixturePlayer(tab.webView, adMustLoad: true)
        XCTAssertFalse(tab.protectionEnabled)
        tab.toggleProtection()
        try await waitUntil {
            (try? await tab.webView.evaluateJavaScript("document.readyState === 'complete' && typeof window.fixtureAdvertisementLoaded === 'undefined' && !!document.querySelector('video')")) as? Bool == true
        }
        try await waitForFixturePlayer(tab.webView, adMustLoad: false)
        XCTAssertTrue(tab.protectionEnabled)
    }

    func testMaintainedElementHidingPreservesAndRestoresPlayersWithSiteRecovery() async throws {
        let tab = BrowserTab(isPrivate: true)
        defer { tab.close() }
        try await requireProtection(tab)
        tab.load(try XCTUnwrap(URL(string: "http://127.0.0.1:8765/element-hiding")))
        try await waitUntil {
            (try? await tab.webView.evaluateJavaScript("document.querySelector('#empty-ad')?.hidden === true")) as? Bool == true
        }
        let playerHidden = try await tab.webView.evaluateJavaScript("document.querySelector('#video-ad').hidden") as? Bool
        XCTAssertEqual(playerHidden, false)
        _ = try await tab.webView.evaluateJavaScript("document.querySelector('#empty-ad').innerHTML='<video controls src=\"/media/sample.mp4?late=1\"></video>'")
        try await waitUntil {
            (try? await tab.webView.evaluateJavaScript("!document.querySelector('#empty-ad').hidden")) as? Bool == true
        }
        XCTAssertTrue(tab.candidates.contains { $0.url.path == "/media/sample.mp4" })
        tab.toggleProtection()
        try await waitUntil { !tab.webView.isLoading }
        try await waitUntil {
            (try? await tab.webView.evaluateJavaScript("document.querySelector('#empty-ad')?.querySelector('video') === null && document.querySelector('#empty-ad')?.hidden === false")) as? Bool == true
        }
        try await Task.sleep(for: .seconds(2))
        let disabledHidden = try await tab.webView.evaluateJavaScript("document.querySelector('#empty-ad').hidden") as? Bool
        XCTAssertEqual(disabledHidden, false)
        tab.toggleProtection()
        try await waitUntil {
            (try? await tab.webView.evaluateJavaScript("document.querySelector('#empty-ad')?.hidden === true")) as? Bool == true
        }
    }

    private func waitForFixturePlayer(_ web: WKWebView, adMustLoad: Bool) async throws {
        do {
            try await waitUntil {
                let expression = "document.readyState === 'complete' && !!document.querySelector('video')" + (adMustLoad ? " && window.fixtureAdvertisementLoaded === true" : "")
                return (try? await web.evaluateJavaScript(expression)) as? Bool == true
            }
            // Force a real media load in the visible WebKit view instead of relying on
            // preload heuristics in an unattached, zero-sized unit-test web view.
            _ = try await web.evaluateJavaScript("(() => { const v=document.querySelector('video'); v.muted=true; v.load(); v.play().catch(()=>{}); return true; })()")
            try await waitUntil {
                let expression = "document.querySelector('video').readyState >= 1" + (adMustLoad ? " && window.fixtureAdvertisementLoaded === true" : "")
                return (try? await web.evaluateJavaScript(expression)) as? Bool == true
            }
        } catch {
            let diagnostic = try? await web.evaluateJavaScript("JSON.stringify({document:document.readyState,video:Array.from(document.querySelectorAll('video')).map(v=>({ready:v.readyState,network:v.networkState,error:v.error?.code}))})")
            let attachment = XCTAttachment(string: diagnostic as? String ?? "WebKit diagnostic unavailable")
            attachment.name = "Authorized fixture player state"
            attachment.lifetime = .keepAlways
            add(attachment)
            XCTFail("Authorized fixture player failed: \(diagnostic as? String ?? "WebKit diagnostic unavailable")")
            throw error
        }
    }

    private static var webKitIsWarm = false

    /// The first page load on a freshly booted CI simulator can take over a minute while WebKit
    /// starts its processes. Pay that cost once, outside the timeouts that check app behavior.
    private func warmUpWebKit() async throws {
        guard !Self.webKitIsWarm else { return }
        Self.webKitIsWarm = true // Attempt this once, so a broken WebKit does not slow every test.
        let webView = WKWebView(frame: .zero)
        webView.load(URLRequest(url: try XCTUnwrap(URL(string: "http://127.0.0.1:8765/"))))
        try await waitUntil(timeout: .seconds(180)) { !webView.isLoading && webView.title?.isEmpty == false }
    }

    private func requireProtection(_ tab: BrowserTab) async throws {
        try await warmUpWebKit()
        try await waitUntil(timeout: .seconds(60)) { tab.protectionReady || tab.protectionError != nil }
        XCTAssertTrue(tab.protectionReady, "The actual bundled production filter must compile")
        XCTAssertNil(tab.protectionError)
        guard tab.protectionReady else { throw NSError(domain: "BundledProtectionFailure", code: 1) }
    }

    private func waitWithDiagnostics(
        _ step: String,
        tab: BrowserTab,
        timeout: Duration = .seconds(25),
        _ condition: () async throws -> Bool
    ) async throws {
        do {
            try await waitUntil(timeout: timeout, condition)
        } catch {
            let jsState = try? await tab.webView.evaluateJavaScript(
                "JSON.stringify({path:location.pathname,readyState:document.readyState,scope:window.__openScreenDiscovery?.scope,videos:document.querySelectorAll('video').length})"
            )
            let candidateList = tab.candidates.map { $0.url.query ?? $0.url.path }
            XCTFail(
                "[\(step)] timed out; url=\(tab.webView.url?.absoluteString ?? "nil"), isLoading=\(tab.webView.isLoading), canGoBack=\(tab.webView.canGoBack), candidates=\(candidateList), errorMessage=\(tab.errorMessage ?? "nil"), js=\(String(describing: jsState))"
            )
            throw error
        }
    }

    private func waitUntil(timeout: Duration = .seconds(25), _ condition: () async throws -> Bool) async throws {
        let deadline = ContinuousClock.now.advanced(by: timeout)
        while ContinuousClock.now < deadline {
            if try await condition() { return }
            try await Task.sleep(for: .milliseconds(50))
        }
        XCTFail("WebKit fixture did not reach the expected state before timeout")
        throw NSError(domain: "BrowserFixtureTimeout", code: 1)
    }
}
