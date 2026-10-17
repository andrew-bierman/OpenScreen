import WebKit

@MainActor
final class WeakDiscoveryHandler: NSObject, WKScriptMessageHandler {
    weak var owner: BrowserTab?
    init(owner: BrowserTab) { self.owner = owner }
    func userContentController(_ userContentController: WKUserContentController, didReceive message: WKScriptMessage) {
        owner?.userContentController(userContentController, didReceive: message)
    }
}
