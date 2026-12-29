import UIKit
import WebKit
import XCTest
@testable import OpenScreen

@MainActor
final class BrowserPageActionsTests: XCTestCase {
    func testOnlyTheAddressFieldCountsAsAddressEditing() {
        let address = UITextField()
        address.keyboardType = .URL
        XCTAssertTrue(BrowserPageView.isAddressField(address))
        XCTAssertFalse(BrowserPageView.isAddressField(UISearchTextField()))
        XCTAssertFalse(BrowserPageView.isAddressField(nil))
    }

    func testFindIsAvailableInNormalAndPrivateTabs() {
        for isPrivate in [false, true] {
            let tab = BrowserTab(isPrivate: isPrivate)
            defer { tab.close() }
            XCTAssertTrue(tab.webView.isFindInteractionEnabled, "private: \(isPrivate)")
            XCTAssertNotNil(tab.webView.findInteraction, "private: \(isPrivate)")
        }
    }

    func testShareableAddressFollowsThePage() async throws {
        let tab = BrowserTab(isPrivate: true)
        defer { tab.close() }
        XCTAssertNil(tab.shareableURL)
        let page = try await loadFixture(in: tab)
        XCTAssertEqual(tab.shareableURL, page)

        // Video sites often change the address without loading a page.
        let next = try XCTUnwrap(URL(string: "http://127.0.0.1:8765/watch?v=next"))
        _ = try await tab.webView.evaluateJavaScript("(() => { history.pushState({}, '', '/watch?v=next'); return true; })()")
        try await waitUntil { tab.shareableURL == next }

        // A page without a web address has nothing to share.
        tab.webView.loadHTMLString("<p>Local page</p>", baseURL: nil)
        try await waitUntil { tab.shareableURL == nil }
    }

    func testCopyLinkWritesTheAddressAsLinkAndText() async throws {
        let pasteboard = UIPasteboard.withUniqueName()
        defer { UIPasteboard.remove(withName: pasteboard.name) }
        let tab = BrowserTab(isPrivate: true)
        defer { tab.close() }
        tab.copyAddress(to: pasteboard)
        XCTAssertEqual(pasteboard.numberOfItems, 0, "A blank tab has no address to copy")

        let page = try await loadFixture(in: tab)
        tab.copyAddress(to: pasteboard)
        XCTAssertEqual(pasteboard.numberOfItems, 1)
        XCTAssertEqual(pasteboard.url, page)
        XCTAssertEqual(pasteboard.string, page.absoluteString)
    }

    func testOnlyPrivateAddressesStayOnThisDeviceAndExpire() throws {
        let now = Date(timeIntervalSince1970: 1_000_000)
        let options = BrowserTab.pasteboardOptions(isPrivate: true, now: now)
        XCTAssertEqual(options[.localOnly] as? Bool, true)
        let expiration = try XCTUnwrap(options[.expirationDate] as? Date)
        XCTAssertEqual(expiration.timeIntervalSince(now), 300)
        XCTAssertTrue(BrowserTab.pasteboardOptions(isPrivate: false, now: now).isEmpty)
    }

    private func loadFixture(in tab: BrowserTab) async throws -> URL {
        let page = try XCTUnwrap(URL(string: "http://127.0.0.1:8765/"))
        tab.load(page)
        // Covers compiling the filter and WebKit's first load on a freshly booted CI simulator.
        try await waitUntil(timeout: .seconds(180)) { tab.visitedURL == page && tab.shareableURL == page }
        return page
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
