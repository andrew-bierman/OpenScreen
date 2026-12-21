import Foundation

/// Decides which part of a visited address may be persisted in bookmarks and history.
///
/// Default is strip-everything: query and fragment can carry bearer credentials (signed or session URLs).
/// The only exception is a small reviewed allowlist of query keys per host that are plain content
/// selectors, so `watch?v=A` and `watch?v=B` stay distinct. Nothing else is ever kept.
public enum SavedAddressPolicy {
    struct Rule {
        /// Matches the host itself or any subdomain (dot boundary), so `evilyoutube.com` never matches.
        let domain: String
        /// Allowed query key and the maximum length of its value.
        let keys: [String: Int]
    }

    static let rules: [Rule] = [
        Rule(domain: "youtube.com", keys: ["v": 16, "list": 48]),
        Rule(domain: "youtu.be", keys: ["list": 48])
    ]

    /// Value must be a short plain token, so a credential or URL cannot ride in an allowed key.
    private static func isPlainToken(_ value: String, maxLength: Int) -> Bool {
        guard !value.isEmpty, value.utf8.count <= maxLength else { return false }
        return value.utf8.allSatisfy { byte in
            (byte >= 0x30 && byte <= 0x39) || (byte >= 0x41 && byte <= 0x5A) || (byte >= 0x61 && byte <= 0x7A) || byte == 0x2D || byte == 0x5F
        }
    }

    static func allowedKeys(forHost host: String) -> [String: Int] {
        let host = host.lowercased()
        var allowed: [String: Int] = [:]
        for rule in rules where host == rule.domain || host.hasSuffix("." + rule.domain) {
            allowed.merge(rule.keys) { current, _ in current }
        }
        return allowed
    }

    /// Returns the address with the fragment removed and the query reduced to allowlisted keys, or nil if not a safe network URL.
    /// Idempotent: sanitizing an already sanitized address returns it unchanged.
    public static func sanitize(_ url: URL) -> URL? {
        guard SafeURL.isNetworkMedia(url), var parts = URLComponents(url: url, resolvingAgainstBaseURL: false) else { return nil }
        parts.fragment = nil
        let allowed = allowedKeys(forHost: parts.host ?? "")
        var kept: [String: String] = [:]
        if !allowed.isEmpty {
            for item in parts.queryItems ?? [] {
                // First occurrence wins; later duplicates are dropped. Keys are case-sensitive.
                guard kept[item.name] == nil, let maxLength = allowed[item.name],
                      let value = item.value, isPlainToken(value, maxLength: maxLength) else { continue }
                kept[item.name] = value
            }
        }
        // Values are plain tokens, so no percent-encoding is needed; keys sorted for stable dedup.
        parts.percentEncodedQuery = kept.isEmpty ? nil : kept.sorted { $0.key < $1.key }.map { "\($0.key)=\($0.value)" }.joined(separator: "&")
        return parts.url
    }
}
