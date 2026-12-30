import Foundation
import WebKit

/// A rule list is immutable and may be attached to each tab's independent controller.
@MainActor
final class BrowserProtectionStore {
    static let shared = BrowserProtectionStore()
    private var list: WKContentRuleList?
    private var didLoad = false
    private var isLoading = false
    private var completions: [@MainActor (WKContentRuleList?) -> Void] = []

    private struct FilterManifest: Decodable {
        struct Output: Decodable {
            let sha256: String
        }
        let output: Output
    }

    func load(completion: @escaping @MainActor (WKContentRuleList?) -> Void) {
        if didLoad { completion(list); return }
        completions.append(completion)
        guard !isLoading else { return }
        isLoading = true

        guard let store = WKContentRuleListStore.default() else {
            finish(nil)
            return
        }
        let identifier = Self.ruleListIdentifier()
        store.lookUpContentRuleList(forIdentifier: identifier) { [weak self] cachedList, _ in
            Task { @MainActor in
                guard let self else { return }
                if let cachedList {
                    self.finish(cachedList)
                    return
                }
                self.compileBundledRuleList(identifier: identifier, in: store)
            }
        }
    }

    private func compileBundledRuleList(identifier: String, in store: WKContentRuleListStore) {
        guard let url = Bundle.main.url(forResource: "blocker", withExtension: "json"),
              let json = try? String(contentsOf: url, encoding: .utf8) else {
            finish(nil)
            return
        }
        store.compileContentRuleList(forIdentifier: identifier, encodedContentRuleList: json) { [weak self] list, _ in
            Task { @MainActor in self?.finish(list) }
        }
    }

    private static func ruleListIdentifier() -> String {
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
