import Foundation

/// Decides which part of a visited address may be persisted in bookmarks and history.
///
/// Default is strip-everything: query and fragment can carry bearer credentials (signed or session URLs).
/// The only exception is a small reviewed allowlist of query keys per host and path that are plain content
/// selectors, so `watch?v=A` and `watch?v=B` stay distinct. Nothing else is ever kept.
public enum SavedAddressPolicy {
    private struct KeyRule {
        /// Exact paths the key may appear on; nil means any path on the host.
        let paths: Set<String>?
        let length: ClosedRange<Int>
    }

    private struct HostRule {
        /// Matches the host itself or any subdomain (dot boundary), so `evilyoutube.com` never matches.
        let domain: String
        let dotDomain: String
        let keys: [String: KeyRule]

        init(domain: String, keys: [String: KeyRule]) {
            self.domain = domain
            self.dotDomain = "." + domain
            self.keys = keys
        }
    }

    private static let rules: [HostRule] = [
        HostRule(domain: "youtube.com", keys: [
            "v": KeyRule(paths: ["/watch"], length: 11...11),
            "list": KeyRule(paths: ["/watch", "/playlist"], length: 1...48)
        ]),
        HostRule(domain: "youtu.be", keys: ["list": KeyRule(paths: nil, length: 1...48)])
    ]

    /// Value must be a short plain token, so a credential or URL cannot ride in an allowed key.
    private static func isPlainToken(_ value: String, length: ClosedRange<Int>) -> Bool {
        guard length.contains(value.utf8.count) else { return false }
        return value.utf8.allSatisfy { byte in
            (byte >= 0x30 && byte <= 0x39) || (byte >= 0x41 && byte <= 0x5A) || (byte >= 0x61 && byte <= 0x7A) || byte == 0x2D || byte == 0x5F
        }
    }

    private static func normalized(host: String) -> String {
        var needsLowercase = false
        for byte in host.utf8 {
            if byte >= 65 && byte <= 90 {
                needsLowercase = true
                break
            }
        }
        var result = needsLowercase ? host.lowercased() : host
        if result.hasSuffix(".") { result.removeLast() }
        return result
    }

    private static func allowedKeys(host: String, path: String) -> [String: KeyRule] {
        let host = normalized(host: host)
        var allowed: [String: KeyRule] = [:]
        for rule in rules where host == rule.domain || host.hasSuffix(rule.dotDomain) {
            for (key, keyRule) in rule.keys where keyRule.paths?.contains(path) ?? true {
                allowed[key] = keyRule
            }
        }
        return allowed
    }

    /// Returns the address with the fragment removed and the query reduced to allowlisted keys, or nil if not a safe network URL.
    /// Idempotent: sanitizing an already sanitized address returns it unchanged.
    public static func sanitize(_ url: URL) -> URL? {
        guard SafeURL.isNetworkMedia(url) else { return nil }
        var hasQueryOrFragment = false
        for byte in url.absoluteString.utf8 {
            if byte == 0x3F || byte == 0x23 { // '?' or '#'
                hasQueryOrFragment = true
                break
            }
        }
        if !hasQueryOrFragment && url.baseURL == nil {
            return url
        }
        guard var parts = URLComponents(url: url, resolvingAgainstBaseURL: false) else { return nil }
        parts.fragment = nil
        if parts.percentEncodedQuery == nil {
            return parts.url
        }
        let allowed = allowedKeys(host: parts.host ?? "", path: parts.path)
        if allowed.isEmpty {
            parts.percentEncodedQuery = nil
            return parts.url
        }
        var seen = Set<String>()
        var kept: [String: String] = [:]
        for item in parts.queryItems ?? [] {
            // First occurrence wins even when malformed, so a later duplicate cannot slip through. Keys are case-sensitive.
            guard seen.insert(item.name).inserted, let rule = allowed[item.name],
                  let value = item.value, isPlainToken(value, length: rule.length) else { continue }
            kept[item.name] = value
        }
        // Values are plain tokens, so no percent-encoding is needed; keys sorted for stable dedup.
        parts.percentEncodedQuery = kept.isEmpty ? nil : kept.sorted { $0.key < $1.key }.map { "\($0.key)=\($0.value)" }.joined(separator: "&")
        return parts.url
    }
}
