import XCTest
import WebKit

@MainActor
final class ProtectionTests: XCTestCase {
    func testUpstreamHidesEmptyAdsAndPreservesVideoContainer() async throws {
        let view = try makeWebView(unprotected: false)
        view.loadHTMLString(Self.html, baseURL: URL(string: "https://fixture.example/"))
        try await waitFor(view, "document.readyState === 'complete' && document.querySelector('#empty').hidden")
        let videoVisible = try await view.evaluateJavaScript("!document.querySelector('#player').hidden && document.querySelector('#player video') !== null") as? Bool
        XCTAssertEqual(videoVisible, true)
        // Content arriving after the hide pass is restored by upstream timed compatibility rechecks.
        _ = try await view.evaluateJavaScript("document.querySelector('#empty').innerHTML = '<video controls></video>'")
        try await waitFor(view, "!document.querySelector('#empty').hidden")
    }

    func testUpstreamPerSiteUnprotectedDomainPreservesEmptyContainer() async throws {
        let view = try makeWebView(unprotected: true)
        view.loadHTMLString(Self.html, baseURL: URL(string: "https://fixture.example/"))
        try await waitFor(view, "document.readyState === 'complete'")
        try await Task.sleep(for: .milliseconds(600))
        let hidden = try await view.evaluateJavaScript("document.querySelector('#empty').hidden") as? Bool
        XCTAssertEqual(hidden, false)
    }

    private static let html = """
    <!doctype html><html><body><div id="empty" class="ad-slot"></div><div id="player" class="ad-slot"><video controls></video></div></body></html>
    """

    private func makeWebView(unprotected: Bool) throws -> WKWebView {
        let url = try XCTUnwrap(Bundle(for: Self.self).url(forResource: "elementHiding", withExtension: "js"))
        var script = try String(contentsOf: url, encoding: .utf8)
        let config: [String: Any] = ["unprotectedTemporary": [], "features": ["elementHiding": ["state": "enabled", "exceptions": [], "settings": ["rules": [["selector": ".ad-slot", "type": "hide-empty"]], "domains": [], "hideTimeouts": [0, 100, 300], "unhideTimeouts": [800, 1200]]]]]
        let preferences: [String: Any] = ["platform": ["name": "ios", "version": "1.0.0"], "debug": false, "sessionKey": UUID().uuidString]
        func json(_ value: Any) throws -> String { String(decoding: try JSONSerialization.data(withJSONObject: value, options: [.sortedKeys]), as: UTF8.self) }
        script = script.replacingOccurrences(of: "$CONTENT_SCOPE$", with: try json(config))
            .replacingOccurrences(of: "$USER_UNPROTECTED_DOMAINS$", with: try json(unprotected ? ["fixture.example"] : []))
            .replacingOccurrences(of: "$USER_PREFERENCES$", with: try json(preferences))
        let configuration = WKWebViewConfiguration()
        configuration.websiteDataStore = .nonPersistent()
        configuration.userContentController.addUserScript(WKUserScript(source: script, injectionTime: .atDocumentStart, forMainFrameOnly: false))
        return WKWebView(frame: CGRect(x: 0, y: 0, width: 320, height: 480), configuration: configuration)
    }

    private func waitFor(_ view: WKWebView, _ condition: String) async throws {
        let deadline = Date().addingTimeInterval(5)
        while Date() < deadline {
            if (try? await view.evaluateJavaScript(condition)) as? Bool == true { return }
            try await Task.sleep(for: .milliseconds(50))
        }
        XCTFail("Upstream protection condition did not become true")
    }
}
