import Foundation

@MainActor
enum BrowserElementHiding {
    private static let template: String? = {
        guard let url = Bundle.main.url(forResource: "ElementHiding", withExtension: "js") else { return nil }
        return try? String(contentsOf: url, encoding: .utf8)
    }()
    private static let configuration: String? = {
        guard let url = Bundle.main.url(forResource: "element-hiding-config", withExtension: "json") else { return nil }
        return try? String(contentsOf: url, encoding: .utf8)
    }()
    static func script(unprotectedDomains: Set<String>) -> String? {
        guard let template, let configuration,
              let domains = try? JSONEncoder().encode(unprotectedDomains.sorted()),
              let preferences = try? JSONSerialization.data(withJSONObject: ["platform": ["name": "ios", "version": "1.0.0"], "debug": false, "sessionKey": UUID().uuidString]) else { return nil }
        return template.replacingOccurrences(of: "$CONTENT_SCOPE$", with: configuration)
            .replacingOccurrences(of: "$USER_UNPROTECTED_DOMAINS$", with: String(decoding: domains, as: UTF8.self))
            .replacingOccurrences(of: "$USER_PREFERENCES$", with: String(decoding: preferences, as: UTF8.self))
    }
}
