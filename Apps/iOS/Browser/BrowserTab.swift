import Foundation
import Observation
import UIKit
import UniformTypeIdentifiers
import WebKit
import CastCore

@MainActor @Observable
final class BrowserTab: NSObject, Identifiable, WKNavigationDelegate, WKUIDelegate, WKScriptMessageHandler {
    let id = UUID()
    let isPrivate: Bool
    let webView: WKWebView
    var title = "New Tab"
    var address = ""
    /// While true, a page that finishes loading leaves `address` alone.
    var isEditingAddress = false
    /// A page finished during the edit, so `address` does not name it yet.
    @ObservationIgnored private var addressIsOutdated = false
    /// The person pressed Stop, and WebKit has not reported the end of that load yet.
    @ObservationIgnored private var isStopping = false
    var isLoading = false
    var estimatedProgress: Double = 0
    var canGoBack = false
    var canGoForward = false
    /// The page's address for Share and Copy Link, or nil on the start page. Observed rather than read from
    /// the web view, because a site can change its address without loading a page.
    private(set) var shareableURL: URL?
    var candidates: [MediaCandidate] = []
    var limitation: String?
    var errorMessage: String?
    var blockedPopups = 0
    var desktop = false
    var protectionReady = false
    var protectionError: String?
    var onVisit: ((BrowserTab) -> Void)?
    var onTitleChange: ((BrowserTab) -> Void)?
    /// Which frames each source was seen in, and the subtitles found in each frame.
    @ObservationIgnored private var sourceFrames: [MediaCandidate.ID: [DiscoveryFrame]] = [:]
    @ObservationIgnored private var frameSubtitles: [DiscoveryFrame: [SubtitleTrack]] = [:]
    @ObservationIgnored private var candidateIndexByID: [MediaCandidate.ID: Int] = [:]
    private var kvoObservations: [NSKeyValueObservation] = []
    private var disabledHosts: Set<String> = []
    private var popupHosts: Set<String> = []
    private var scope = UUID().uuidString
    private var pendingScope: String?
    private var documentRevision = 0
    /// The page reported through onVisit, until another document commits.
    private(set) var visitedURL: URL?
    private var rules: WKContentRuleList?
    private var ready = false
    private var pendingURL: URL?
    private static let discoveryScriptTemplate: String? = {
        guard let url = Bundle.main.url(forResource: "Discovery", withExtension: "js") else { return nil }
        return try? String(contentsOf: url, encoding: .utf8)
    }()
    var protectionEnabled: Bool { !disabledHosts.contains(webView.url?.host ?? "") }

    init(isPrivate: Bool = false) {
        self.isPrivate = isPrivate
        let configuration = WKWebViewConfiguration()
        configuration.websiteDataStore = isPrivate ? .nonPersistent() : .default()
        configuration.preferences.javaScriptCanOpenWindowsAutomatically = false
        configuration.allowsInlineMediaPlayback = true
        webView = WKWebView(frame: .zero, configuration: configuration)
        super.init()
        webView.navigationDelegate = self
        webView.uiDelegate = self
        webView.allowsBackForwardNavigationGestures = true
        webView.isFindInteractionEnabled = true
        configuration.userContentController.add(WeakDiscoveryHandler(owner: self), name: "discovery")
        kvoObservations = [
            webView.observe(\.isLoading, options: [.new]) { [weak self] view, _ in
                Task { @MainActor in self?.isLoading = view.isLoading }
            },
            webView.observe(\.estimatedProgress, options: [.new]) { [weak self] view, _ in
                Task { @MainActor in self?.estimatedProgress = view.estimatedProgress }
            },
            webView.observe(\.canGoBack, options: [.new]) { [weak self] view, _ in
                Task { @MainActor in self?.canGoBack = view.canGoBack }
            },
            webView.observe(\.canGoForward, options: [.new]) { [weak self] view, _ in
                Task { @MainActor in self?.canGoForward = view.canGoForward }
            },
            webView.observe(\.url, options: [.new]) { [weak self] view, _ in
                Task { @MainActor in self?.shareableURL = view.url.flatMap { SafeURL.isNetworkMedia($0) ? $0 : nil } }
            },
            // WebKit can deliver the title after the navigation finishes.
            webView.observe(\.title, options: [.new]) { [weak self] _, _ in
                Task { @MainActor in self?.updateTitle() }
            }
        ]
        installScript()
        compileProtection()
    }

    func loadAddress() {
        addressIsOutdated = false
        let input = address.trimmingCharacters(in: .whitespacesAndNewlines)
        // URL would encode the spaces of a search into a host name that cannot exist.
        let host = (input.range(of: "://").map { input[$0.upperBound...] } ?? input[...]).prefix { !"/?#".contains($0) }
        guard !host.contains(where: \.isWhitespace) else {
            errorMessage = "Enter a website address, such as example.com."
            return
        }
        guard let url = URL(string: input.contains("://") ? input : "https://" + input), SafeURL.isNetworkMedia(url) else {
            errorMessage = "Enter a valid HTTP or HTTPS address."
            return
        }
        load(url)
    }

    func load(_ url: URL) {
        guard SafeURL.isNetworkMedia(url) else { return }
        guard ready else { pendingURL = url; return }
        isStopping = false
        applyProtection(host: url.host)
        webView.load(URLRequest(url: url))
    }

    func stopLoading() {
        isStopping = true
        webView.stopLoading()
    }

    /// Drops the current sources at once, so an expired link cannot be picked while the page reloads.
    /// A failed reload rescans the page that is still showing.
    func reloadForDiscovery() {
        clearDiscoveredMedia()
        webView.reload()
    }

    func toggleProtection() {
        guard let host = webView.url?.host else { return }
        if disabledHosts.contains(host) { disabledHosts.remove(host) } else { disabledHosts.insert(host) }
        applyProtection(host: host)
        installScript()
        webView.reload()
    }

    func allowPopups() {
        guard let host = webView.url?.host else { return }
        popupHosts.insert(host)
        webView.configuration.preferences.javaScriptCanOpenWindowsAutomatically = true
        blockedPopups = 0
        webView.reload()
    }

    func toggleDesktop() { desktop.toggle(); webView.reload() }

    func findOnPage() { webView.findInteraction?.presentFindNavigator(showingReplace: false) }

    func dismissFind() { webView.findInteraction?.dismissFindNavigator() }

    func copyAddress(to pasteboard: UIPasteboard = .general) {
        guard let url = shareableURL else { return }
        pasteboard.setItems(
            [[UTType.url.identifier: url, UTType.utf8PlainText.identifier: url.absoluteString]],
            options: Self.pasteboardOptions(isPrivate: isPrivate)
        )
    }

    /// Keeps a private address off the person's other devices, and off this one after five minutes.
    static func pasteboardOptions(isPrivate: Bool, now: Date = .now) -> [UIPasteboard.OptionsKey: Any] {
        isPrivate ? [.localOnly: true, .expirationDate: now.addingTimeInterval(5 * 60)] : [:]
    }

    func close() {
        documentRevision += 1
        kvoObservations.removeAll()
        webView.stopLoading()
        pendingURL = nil
        webView.configuration.userContentController.removeScriptMessageHandler(forName: "discovery")
        webView.configuration.userContentController.removeAllUserScripts()
        webView.navigationDelegate = nil
        webView.uiDelegate = nil
        clearDiscoveredMedia()
        onVisit = nil
        onTitleChange = nil
    }

    private func compileProtection() {
        BrowserProtectionStore.shared.load { [weak self] list in
            self?.finishProtection(list)
        }
    }

    private func finishProtection(_ list: WKContentRuleList?) {
        rules = list
        protectionReady = list != nil
        if list == nil { protectionError = "Protection could not load. Browsing is available without filtering." }
        ready = true
        if let url = pendingURL { pendingURL = nil; load(url) }
    }

    private func applyProtection(host: String?) {
        let controller = webView.configuration.userContentController
        controller.removeAllContentRuleLists()
        if !disabledHosts.contains(host ?? ""), let rules { controller.add(rules) }
        webView.configuration.preferences.javaScriptCanOpenWindowsAutomatically = popupHosts.contains(host ?? "")
    }

    private func installScript(for scriptScope: String? = nil) {
        let controller = webView.configuration.userContentController
        controller.removeAllUserScripts()
        if let protection = BrowserElementHiding.script(unprotectedDomains: disabledHosts) {
            controller.addUserScript(WKUserScript(source: protection, injectionTime: .atDocumentStart, forMainFrameOnly: true))
        } else {
            protectionError = "Page cleanup could not load. Network filtering remains available."
        }
        guard let template = Self.discoveryScriptTemplate else {
            errorMessage = "Media discovery could not load."; return
        }
        controller.addUserScript(WKUserScript(source: template.replacingOccurrences(of: "__NAVIGATION_SCOPE__", with: scriptScope ?? scope), injectionTime: .atDocumentStart, forMainFrameOnly: false))
    }

    func webView(_ webView: WKWebView, decidePolicyFor navigationAction: WKNavigationAction, preferences: WKWebpagePreferences, decisionHandler: @escaping @MainActor (WKNavigationActionPolicy, WKWebpagePreferences) -> Void) {
        preferences.preferredContentMode = desktop ? .desktop : .mobile
        guard let url = navigationAction.request.url else {
            decisionHandler(.cancel, preferences); return
        }
        // srcdoc is an internal frame document, not an external navigation scheme.
        let isEmbeddedDocument = navigationAction.targetFrame?.isMainFrame == false && url.absoluteString == "about:srcdoc"
        guard SafeURL.isNetworkMedia(url) || url.absoluteString == "about:blank" || isEmbeddedDocument else {
            decisionHandler(.cancel, preferences); return
        }
        if navigationAction.targetFrame?.isMainFrame == true {
            var current = webView.url.flatMap { URLComponents(url: $0, resolvingAgainstBaseURL: false) }
            var destination = URLComponents(url: url, resolvingAgainstBaseURL: false)
            let changesFragment = current?.fragment != destination?.fragment
            current?.fragment = nil
            destination?.fragment = nil
            if !(changesFragment && current?.url == destination?.url) {
                pendingScope = UUID().uuidString
                installScript(for: pendingScope)
                applyProtection(host: url.host)
            }
        }
        decisionHandler(.allow, preferences)
    }

    func webView(_ webView: WKWebView, didCommit navigation: WKNavigation!) {
        documentRevision += 1
        if let pendingScope { scope = pendingScope }
        pendingScope = nil
        visitedURL = nil
        title = pageTitle ?? webView.url?.host ?? "New Tab"
        clearDiscoveredMedia()
        limitation = nil
        errorMessage = nil
        isStopping = false
        // Not only when the page finishes, because Stop can keep it from ever finishing.
        showPageAddress()
    }

    private func showPageAddress() {
        if isEditingAddress { addressIsOutdated = true } else { address = webView.url?.absoluteString ?? "" }
    }

    /// Shows the page's own address again if one arrived during an edit that was not submitted.
    func endAddressEditing() {
        isEditingAddress = false
        guard addressIsOutdated else { return }
        addressIsOutdated = false
        address = webView.url?.absoluteString ?? ""
    }

    func webView(_ webView: WKWebView, didFinish navigation: WKNavigation!) {
        reconcileDiscoveryDocument()
        title = String((pageTitle ?? webView.url?.host ?? "Page").prefix(256))
        showPageAddress()
        visitedURL = webView.url
        onVisit?(self)
    }

    /// The document's own title, or nil while WebKit has not reported one.
    var pageTitle: String? { webView.title.flatMap { $0.isEmpty ? nil : $0 } }

    private func updateTitle() {
        guard let pageTitle else { return }
        title = String(pageTitle.prefix(256))
        onTitleChange?(self)
    }

    /// A navigation the person or the page replaced, such as a new tap while loading, is not a failure.
    nonisolated static func isCancellation(_ error: Error) -> Bool {
        let error = error as NSError
        return error.domain == NSURLErrorDomain && error.code == NSURLErrorCancelled
    }

    func webView(_ webView: WKWebView, didFail navigation: WKNavigation!, withError error: Error) {
        isStopping = false
        guard !Self.isCancellation(error) else { return }
        errorMessage = "The page could not load. Check your connection and reload."
    }
    func webView(_ webView: WKWebView, didFailProvisionalNavigation navigation: WKNavigation!, withError error: Error) {
        // The earlier page is still showing. Without one, the typed address stays for another try.
        if isStopping, webView.url != nil { showPageAddress() }
        isStopping = false
        guard !Self.isCancellation(error) else { return }
        pendingScope = nil
        reconcileDiscoveryDocument()
        installScript()
        applyProtection(host: webView.url?.host)
        errorMessage = "The page could not load. Check your connection and reload."
    }

    private func reconcileDiscoveryDocument(attempt: Int = 0) {
        let expectedURL = webView.url
        let revision = documentRevision
        webView.evaluateJavaScript("window.__openScreenDiscovery?.scope") { [weak self] value, error in
            guard let self, self.documentRevision == revision, self.webView.url == expectedURL else { return }
            guard error == nil, let documentScope = value as? String else {
                // Back-forward cache restoration can briefly reject JS evaluation while thawing.
                guard attempt < 5 else { return }
                Task { @MainActor [weak self] in
                    try? await Task.sleep(for: .milliseconds(50))
                    guard let self, self.documentRevision == revision, self.webView.url == expectedURL else { return }
                    self.reconcileDiscoveryDocument(attempt: attempt + 1)
                }
                return
            }
            self.scope = documentScope
            self.installScript()
            self.webView.evaluateJavaScript("window.__openScreenDiscovery?.rescan()", completionHandler: nil)
        }
    }

    func webView(_ webView: WKWebView, createWebViewWith configuration: WKWebViewConfiguration, for navigationAction: WKNavigationAction, windowFeatures: WKWindowFeatures) -> WKWebView? {
        if navigationAction.navigationType == .linkActivated || popupHosts.contains(webView.url?.host ?? "") {
            if let url = navigationAction.request.url, SafeURL.isNetworkMedia(url) { load(url) }
        } else { blockedPopups += 1 }
        return nil
    }

    func userContentController(_ userContentController: WKUserContentController, didReceive message: WKScriptMessage) {
        guard let payload = message.body as? [String: Any], payload["scope"] as? String == scope else { return }
        if let note = payload["limitation"] as? String { limitation = String(note.prefix(256)); return }
        let frame = DiscoveryFrame(message.frameInfo)
        if let sub = payload["subtitle"] as? [String: Any],
           frameSubtitles.values.reduce(0, { $0 + $1.count }) < 32,
           let urlString = sub["url"] as? String, urlString.utf8.count <= 8192,
           let subURL = URL(string: urlString),
           let track = try? SubtitleTrack(
               url: subURL,
               language: sub["language"] as? String ?? "en",
               label: sub["label"] as? String ?? "Subtitles"
           ),
           frameSubtitles[frame]?.contains(where: { $0.id == track.id }) != true {
            frameSubtitles[frame, default: []].append(track)
            for (id, frames) in sourceFrames where frames.contains(frame) { updateSubtitles(of: id) }
            return
        }
        guard let value = payload["url"] as? String, value.utf8.count <= 8192, let url = URL(string: value), let pageURL = webView.url, SafeURL.isNetworkMedia(pageURL) else { return }
        let type = payload["type"] as? String ?? ""
        let kind: MediaKind? = type.localizedCaseInsensitiveContains("mpegurl") ? .hls : type.localizedCaseInsensitiveContains("dash") ? .dash : nil
        guard let candidate = try? MediaCandidate(url: url, pageURL: pageURL, title: String((payload["title"] as? String ?? "Video").prefix(512)), kind: kind, source: String((payload["source"] as? String ?? "Page hint").prefix(128)), height: payload["height"] as? Int, isPrivate: isPrivate) else { return }
        if candidateIndexByID[candidate.id] == nil {
            guard candidates.count < 160 else { return }
            candidateIndexByID[candidate.id] = candidates.count
            candidates.append(candidate)
        }
        let frames = sourceFrames[candidate.id] ?? []
        guard frames.count < 32, !frames.contains(frame) else { return }
        sourceFrames[candidate.id] = frames + [frame]
        updateSubtitles(of: candidate.id)
    }

    /// Gives a source the subtitles of every frame it was seen in, whichever was reported first.
    private func updateSubtitles(of id: MediaCandidate.ID) {
        guard let index = candidateIndexByID[id], candidates.indices.contains(index) else { return }
        var tracks: [SubtitleTrack] = []
        var seenTrackIDs: Set<SubtitleTrack.ID> = []
        for frame in sourceFrames[id] ?? [] {
            for track in frameSubtitles[frame] ?? [] where seenTrackIDs.insert(track.id).inserted {
                tracks.append(track)
            }
        }
        let existing = candidates[index]
        guard existing.subtitles != tracks, let updated = try? MediaCandidate(
            url: existing.url, pageURL: existing.pageURL, title: existing.title, kind: existing.kind,
            source: existing.source, height: existing.height, isPrivate: existing.isPrivate, subtitles: tracks
        ) else { return }
        candidates[index] = updated
    }

    private func clearDiscoveredMedia() {
        candidates = []
        candidateIndexByID = [:]
        sourceFrames = [:]
        frameSubtitles = [:]
    }
}

/// The frame a discovery message came from, as WebKit reports it. The page cannot choose it.
private struct DiscoveryFrame: Hashable {
    let isMain: Bool
    let origin: String
    /// Nil for the main frame, whose address can change without a new document.
    let url: URL?

    @MainActor init(_ info: WKFrameInfo) {
        let security = info.securityOrigin
        isMain = info.isMainFrame
        origin = "\(security.protocol)://\(security.host):\(security.port)"
        url = info.isMainFrame ? nil : info.request.url
    }
}
