import Foundation
import WebKit

private struct FilterManifest: Decodable, Sendable {
    struct Output: Decodable, Sendable {
        let sha256: String
    }
    let output: Output
}

/// A rule list is immutable and may be attached to each tab's independent controller.
@MainActor
final class BrowserProtectionStore {
    static let shared = BrowserProtectionStore()
    private var list: WKContentRuleList?
    private var didLoad = false
    private var isLoading = false
    private var resolvedIdentifier: String?
    private var completions: [@MainActor (WKContentRuleList?) -> Void] = []

    func load(completion: @escaping @MainActor (WKContentRuleList?) -> Void) {
        if didLoad { completion(list); return }
        completions.append(completion)
        guard !isLoading else { return }
        isLoading = true

        // Prewarm element-hiding template parsing off-main while WebKit resolves the rule list.
        BrowserElementHiding.prewarm()

        guard WKContentRuleListStore.default() != nil else {
            finish(nil)
            return
        }
        if let identifier = resolvedIdentifier {
            lookupRuleList(identifier: identifier)
            return
        }
        Task { [weak self] in
            let identifier = await Task.detached(priority: .userInitiated) {
                Self.loadRuleListIdentifier()
            }.value
            guard let self else { return }
            self.resolvedIdentifier = identifier
            self.lookupRuleList(identifier: identifier)
        }
    }

    private func lookupRuleList(identifier: String) {
        guard let store = WKContentRuleListStore.default() else {
            finish(nil)
            return
        }
        store.lookUpContentRuleList(forIdentifier: identifier) { [weak self] cachedList, _ in
            Task { @MainActor in
                guard let self else { return }
                if let cachedList {
                    self.finish(cachedList)
                    return
                }
                self.compileBundledRuleList(identifier: identifier)
            }
        }
    }

    private func compileBundledRuleList(identifier: String) {
        Task { [weak self] in
            let json = await Task.detached(priority: .userInitiated) {
                Self.loadBlockerJSON()
            }.value
            guard let self else { return }
            guard let json, let store = WKContentRuleListStore.default() else {
                self.finish(nil)
                return
            }
            store.compileContentRuleList(forIdentifier: identifier, encodedContentRuleList: json) { [weak self] list, _ in
                Task { @MainActor in self?.finish(list) }
            }
        }
    }

    nonisolated private static func loadBlockerJSON() -> String? {
        guard let url = Bundle.main.url(forResource: "blocker", withExtension: "json") else {
            return nil
        }
        return try? String(contentsOf: url, encoding: .utf8)
    }

    nonisolated private static func loadRuleListIdentifier() -> String {
        guard let manifestURL = Bundle.main.url(forResource: "filter-manifest", withExtension: "json"),
              let data = try? Data(contentsOf: manifestURL),
              let manifest = try? JSONDecoder().decode(FilterManifest.self, from: data),
              !manifest.output.sha256.isEmpty else {
            return "bundled-protection"
        }
        return "bundled-protection-\(manifest.output.sha256.prefix(16))"
    }

    private func finish(_ list: WKContentRuleList?) {
        self.list = list
        didLoad = true
        isLoading = false
        let callbacks = completions
        completions.removeAll()
        for completion in callbacks { completion(list) }
    }
}
