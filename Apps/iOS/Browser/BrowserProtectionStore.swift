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

    func load(completion: @escaping @MainActor (WKContentRuleList?) -> Void) {
        if didLoad { completion(list); return }
        completions.append(completion)
        guard !isLoading else { return }
        isLoading = true
        guard let url = Bundle.main.url(forResource: "blocker", withExtension: "json"),
              let json = try? String(contentsOf: url, encoding: .utf8) else {
            finish(nil)
            return
        }
        WKContentRuleListStore.default().compileContentRuleList(forIdentifier: "bundled-protection", encodedContentRuleList: json) { [weak self] list, _ in
            Task { @MainActor in self?.finish(list) }
        }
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
