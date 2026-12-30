import Foundation

public enum SourceContextError: Error, Equatable, Sendable {
    case unsupportedURL
    case tooManyHeaders
    case headerTooLarge
    case invalidHeaderName
    case invalidHeaderValue
    case redirectLimitExceeded
    case privateSessionMismatch
}

/// Sanitized outbound HTTP header set for source-context relay forwarding.
/// Sensitive credentials (`Cookie`, `Authorization`) and query tokens are strictly redacted
/// from `description` and `debugDescription`.
public struct SourceContextHeaders: Equatable, Sendable, CustomStringConvertible, CustomDebugStringConvertible {
    public let targetURL: URL
    public let isPrivateSession: Bool
    public let headers: [String: String]

    public var safeTargetDescription: String { SafeURL.display(targetURL) }

    public var description: String {
        let redacted = headers.keys.sorted().map { key -> String in
            let lower = key.lowercased()
            if lower == "cookie" || lower == "authorization" || lower == "proxy-authorization" {
                return "\(key): <redacted>"
            }
            return "\(key): \(headers[key] ?? "")"
        }.joined(separator: ", ")
        return "SourceContextHeaders(\(safeTargetDescription), private: \(isPrivateSession), [\(redacted)])"
    }

    public var debugDescription: String { description }

    public init(targetURL: URL, isPrivateSession: Bool, headers: [String: String]) {
        self.targetURL = targetURL
        self.isPrivateSession = isPrivateSession
        self.headers = headers
    }
}

/// Strict outbound header sanitizer and redirect boundary for Source-Context HTTP relay requests.
///
/// Security invariants:
/// - Allows only safe media context headers (`Referer`, `Origin`, `User-Agent`, `Range`, `Accept`, `Accept-Language`).
/// - Permits `Cookie` and `Authorization` ONLY when `allowSameOriginAuth == true` AND the target shares
///   exact `(scheme, host, port)` origin with `pageOriginURL`.
/// - Unconditionally strips `Cookie` and `Authorization` across cross-origin redirects.
/// - Enforces `SafeURL.isNetworkMedia`, CRLF/control-character rejection, header count/byte caps,
///   redirect depth limits, and strict private-vs-public session isolation.
public struct SourceContextPolicy: Equatable, Sendable {
    public static let defaultMaxHeaderCount = 12
    public static let defaultMaxHeaderValueBytes = 4096
    public static let defaultMaxRedirects = 3

    private static let baselineAllowedHeaders: [String: String] = [
        "referer": "Referer",
        "origin": "Origin",
        "user-agent": "User-Agent",
        "range": "Range",
        "accept": "Accept",
        "accept-language": "Accept-Language"
    ]

    private static let authAllowedHeaders: [String: String] = [
        "cookie": "Cookie",
        "authorization": "Authorization"
    ]

    public let allowSameOriginAuth: Bool
    public let maxHeaderCount: Int
    public let maxHeaderValueBytes: Int
    public let maxRedirects: Int

    public init(
        allowSameOriginAuth: Bool = false,
        maxHeaderCount: Int = defaultMaxHeaderCount,
        maxHeaderValueBytes: Int = defaultMaxHeaderValueBytes,
        maxRedirects: Int = defaultMaxRedirects
    ) {
        self.allowSameOriginAuth = allowSameOriginAuth
        self.maxHeaderCount = max(1, maxHeaderCount)
        self.maxHeaderValueBytes = max(64, maxHeaderValueBytes)
        self.maxRedirects = max(0, maxRedirects)
    }

    /// Sanitizes raw outbound headers for `targetURL` while enforcing private-session isolation
    /// and same-origin auth boundaries.
    public func sanitize(
        rawHeaders: [String: String],
        for targetURL: URL,
        pageOriginURL: URL? = nil,
        sessionIsPrivate: Bool = false,
        sourceIsPrivate: Bool = false
    ) throws -> SourceContextHeaders {
        guard SafeURL.isNetworkMedia(targetURL) else {
            throw SourceContextError.unsupportedURL
        }
        guard sessionIsPrivate == sourceIsPrivate else {
            throw SourceContextError.privateSessionMismatch
        }
        guard rawHeaders.count <= maxHeaderCount * 2 else {
            throw SourceContextError.tooManyHeaders
        }

        let sameOriginAuthAllowed = allowSameOriginAuth
            && pageOriginURL.map { Self.hasSameOrigin($0, targetURL) } == true

        var sanitized: [String: String] = [:]
        sanitized.reserveCapacity(min(rawHeaders.count, maxHeaderCount))

        for (rawName, rawValue) in rawHeaders {
            let trimmedName = rawName.trimmingCharacters(in: .whitespacesAndNewlines)
            guard Self.isValidHeaderToken(trimmedName) else {
                throw SourceContextError.invalidHeaderName
            }
            let lowerName = trimmedName.lowercased()

            let canonicalName: String?
            if let base = Self.baselineAllowedHeaders[lowerName] {
                canonicalName = base
            } else if sameOriginAuthAllowed, let auth = Self.authAllowedHeaders[lowerName] {
                canonicalName = auth
            } else {
                canonicalName = nil
            }
            guard let canonicalName else { continue }

            let cleanedValue = rawValue.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !cleanedValue.isEmpty else { continue }
            guard Self.isSafeHeaderValue(cleanedValue) else {
                throw SourceContextError.invalidHeaderValue
            }
            guard cleanedValue.utf8.count <= maxHeaderValueBytes else {
                throw SourceContextError.headerTooLarge
            }

            if canonicalName == "Referer", let refURL = URL(string: cleanedValue) {
                guard SafeURL.isNetworkMedia(refURL) else { continue }
                // Strip query/fragment from Referer when crossing origins.
                if let pageOriginURL, !Self.hasSameOrigin(pageOriginURL, targetURL) {
                    var comps = URLComponents(url: refURL, resolvingAgainstBaseURL: false)
                    comps?.query = nil
                    comps?.fragment = nil
                    if let stripped = comps?.url?.absoluteString {
                        sanitized[canonicalName] = stripped
                        continue
                    }
                }
            }

            sanitized[canonicalName] = cleanedValue
            if sanitized.count > maxHeaderCount {
                throw SourceContextError.tooManyHeaders
            }
        }

        return SourceContextHeaders(
            targetURL: targetURL,
            isPrivateSession: sessionIsPrivate,
            headers: sanitized
        )
    }

    /// Re-evaluates sanitized headers across an HTTP redirect hop, stripping `Cookie` and
    /// `Authorization` unconditionally when the redirect crosses origins or downgrades HTTPS -> HTTP.
    public func headersForRedirect(
        existing: SourceContextHeaders,
        to nextURL: URL,
        hop: Int
    ) throws -> SourceContextHeaders {
        guard hop >= 1 && hop <= maxRedirects else {
            throw SourceContextError.redirectLimitExceeded
        }
        guard SafeURL.isNetworkMedia(nextURL) else {
            throw SourceContextError.unsupportedURL
        }

        let sameOrigin = Self.hasSameOrigin(existing.targetURL, nextURL)
        let downgradedFromHTTPS = existing.targetURL.scheme?.lowercased() == "https"
            && nextURL.scheme?.lowercased() == "http"

        var nextHeaders = existing.headers
        if !sameOrigin || downgradedFromHTTPS {
            nextHeaders.removeValue(forKey: "Cookie")
            nextHeaders.removeValue(forKey: "Authorization")
            if let referer = nextHeaders["Referer"],
               let refURL = URL(string: referer),
               var comps = URLComponents(url: refURL, resolvingAgainstBaseURL: false) {
                comps.query = nil
                comps.fragment = nil
                if downgradedFromHTTPS {
                    nextHeaders.removeValue(forKey: "Referer")
                } else if let trimmed = comps.url?.absoluteString {
                    nextHeaders["Referer"] = trimmed
                }
            }
        }

        return SourceContextHeaders(
            targetURL: nextURL,
            isPrivateSession: existing.isPrivateSession,
            headers: nextHeaders
        )
    }

    public static func hasSameOrigin(_ lhs: URL, _ rhs: URL) -> Bool {
        guard let ls = lhs.scheme?.lowercased(),
              let rs = rhs.scheme?.lowercased(),
              ls == rs,
              let lh = lhs.host?.lowercased(),
              let rh = rhs.host?.lowercased(),
              lh == rh else {
            return false
        }
        return effectivePort(for: lhs, scheme: ls) == effectivePort(for: rhs, scheme: rs)
    }

    private static func effectivePort(for url: URL, scheme: String) -> Int? {
        if let port = url.port { return port }
        switch scheme {
        case "http": return 80
        case "https": return 443
        default: return nil
        }
    }

    private static func isValidHeaderToken(_ name: String) -> Bool {
        guard !name.isEmpty, name.utf8.count <= 64 else { return false }
        return name.utf8.allSatisfy { b in
            (b >= 48 && b <= 57) || (b >= 65 && b <= 90) || (b >= 97 && b <= 122) || b == 45 || b == 95
        }
    }

    private static func isSafeHeaderValue(_ value: String) -> Bool {
        for byte in value.utf8 {
            if byte == 0x0D || byte == 0x0A || byte == 0x00 || byte == 0x7F {
                return false
            }
            if byte < 0x20 && byte != 0x09 {
                return false
            }
        }
        return true
    }
}
