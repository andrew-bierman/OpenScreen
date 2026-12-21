import Foundation
#if canImport(Darwin)
import Darwin
#elseif canImport(Glibc)
import Glibc
#endif

/// Limits and host rules for fetching subtitle files from a signed URL.
/// Signed URLs are never logged or included in errors; use `SafeURL.display`.
public enum SubtitleFetchPolicy {
    public static let maxBytes = 2_000_000
    public static let requestTimeout: TimeInterval = 10
    public static let resourceTimeout: TimeInterval = 20
    public static let maxRedirects = 3
    /// Maximum subtitle tracks carried by one receiver command.
    public static let maxTracksPerCommand = 16

    /// https is allowed to any public host; http only when the host equals the media's host.
    /// Loopback, private, link-local, unique-local and `.local` hosts are always rejected.
    public static func isFetchable(_ url: URL, mediaURL: URL) -> Bool {
        guard SafeURL.isNetworkMedia(url), let scheme = url.scheme?.lowercased(),
              let host = normalizedHost(url), isPublicHost(host) else { return false }
        switch scheme {
        case "https": return true
        case "http": return normalizedHost(mediaURL) == host
        default: return false
        }
    }

    /// Re-applied on every redirect hop.
    public static func isRedirectAllowed(from current: URL, to next: URL, mediaURL: URL, hops: Int) -> Bool {
        hops <= maxRedirects && isFetchable(next, mediaURL: mediaURL)
            // Never downgrade https to http.
            && !(current.scheme?.lowercased() == "https" && next.scheme?.lowercased() == "http")
    }

    /// Streaming byte cap helper: true when `current + incoming` still fits.
    public static func canAccept(currentBytes: Int, adding incoming: Int = 1) -> Bool {
        currentBytes >= 0 && incoming >= 0 && currentBytes <= maxBytes - incoming
    }

    public static func isAcceptableStatus(_ status: Int) -> Bool { status == 200 }

    public static func normalizedHost(_ url: URL) -> String? {
        guard var host = url.host?.lowercased(), !host.isEmpty else { return nil }
        if host.hasPrefix("["), host.hasSuffix("]") { host = String(host.dropFirst().dropLast()) }
        while host.hasSuffix(".") { host.removeLast() }
        return host.isEmpty ? nil : host
    }

    public static func isPublicHost(_ rawHost: String) -> Bool {
        var host = rawHost.lowercased()
        if host.hasPrefix("["), host.hasSuffix("]") { host = String(host.dropFirst().dropLast()) }
        while host.hasSuffix(".") { host.removeLast() }
        guard !host.isEmpty else { return false }
        if host.contains(":") {
            let bare = host.split(separator: "%", maxSplits: 1).first.map(String.init) ?? host
            var addr = in6_addr()
            guard inet_pton(AF_INET6, bare, &addr) == 1 else { return false }
            return withUnsafeBytes(of: &addr) { isPublicIPv6(Array($0)) }
        }
        var v4 = in_addr()
        if inet_aton(host, &v4) != 0 {   // also covers legacy forms such as 127.1 and 2130706433
            let value = UInt32(bigEndian: v4.s_addr)
            return isPublicIPv4(UInt8(value >> 24), UInt8((value >> 16) & 255), UInt8((value >> 8) & 255), UInt8(value & 255))
        }
        if host.allSatisfy({ $0.isNumber || $0 == "." || $0 == "x" }) && host.first?.isNumber == true { return false }
        if host == "localhost" || host.hasSuffix(".localhost") || host.hasSuffix(".local")
            || host.hasSuffix(".internal") || host.hasSuffix(".home.arpa") || host.hasSuffix(".lan") { return false }
        return host.contains(".")
    }

    static func isPublicIPv4(_ a: UInt8, _ b: UInt8, _ c: UInt8, _ d: UInt8) -> Bool {
        switch (a, b) {
        case (0, _), (10, _), (127, _): return false
        case (100, 64...127): return false
        case (169, 254): return false
        case (172, 16...31): return false
        case (192, 168): return false
        case (192, 0) where c == 0 || c == 2: return false
        case (198, 18...19): return false
        case (224...255, _): return false
        default: return true
        }
    }

    static func isPublicIPv6(_ b: [UInt8]) -> Bool {
        guard b.count == 16 else { return false }
        if b.allSatisfy({ $0 == 0 }) { return false }                                        // ::
        if b[0..<15].allSatisfy({ $0 == 0 }) && b[15] == 1 { return false }                   // ::1
        if b[0] == 0xfe && (b[1] & 0xc0) == 0x80 { return false }                             // fe80::/10
        if (b[0] & 0xfe) == 0xfc { return false }                                             // fc00::/7
        if b[0] == 0xff { return false }                                                      // multicast
        if b[0] == 0xfe && (b[1] & 0xc0) == 0xc0 { return false }                             // fec0::/10 site-local
        let mapped = b[0..<10].allSatisfy { $0 == 0 } && b[10] == 0xff && b[11] == 0xff       // ::ffff:a.b.c.d
        let compatible = b[0..<12].allSatisfy { $0 == 0 }                                     // ::a.b.c.d
        let nat64 = b[0] == 0 && b[1] == 0x64 && b[2] == 0xff && b[3] == 0x9b && b[4..<12].allSatisfy { $0 == 0 }
        if mapped || compatible || nat64 { return isPublicIPv4(b[12], b[13], b[14], b[15]) }
        if b[0] == 0x20 && b[1] == 0x02 { return isPublicIPv4(b[2], b[3], b[4], b[5]) }       // 6to4
        return true
    }

    /// Drops trailing tracks until at most `maxCount` remain and `fits` accepts the result.
    /// `fits` should report whether the full encoded command is within the wire limit.
    public static func trimmed(
        _ subtitles: [ReceiverSubtitle],
        maxCount: Int = maxTracksPerCommand,
        fits: ([ReceiverSubtitle]) -> Bool
    ) -> [ReceiverSubtitle] {
        var kept = Array(subtitles.prefix(max(0, maxCount)))
        while !kept.isEmpty && !fits(kept) { kept.removeLast() }
        return kept
    }
}

public enum SubtitleFetchError: Error, Equatable, Sendable {
    case blockedHost, badStatus, tooLarge, notText
}

/// Fetches subtitle text under `SubtitleFetchPolicy`. Errors carry no URLs.
public enum SubtitleFetcher {
    public static func fetchText(from url: URL, mediaURL: URL) async throws -> String {
        guard SubtitleFetchPolicy.isFetchable(url, mediaURL: mediaURL) else { throw SubtitleFetchError.blockedHost }
        let configuration = URLSessionConfiguration.ephemeral
        configuration.timeoutIntervalForRequest = SubtitleFetchPolicy.requestTimeout
        configuration.timeoutIntervalForResource = SubtitleFetchPolicy.resourceTimeout
        configuration.httpCookieStorage = nil
        configuration.urlCredentialStorage = nil
        let session = URLSession(configuration: configuration)
        defer { session.finishTasksAndInvalidate() }
        var request = URLRequest(url: url, timeoutInterval: SubtitleFetchPolicy.requestTimeout)
        request.httpShouldHandleCookies = false
        let (bytes, response) = try await session.bytes(for: request, delegate: RedirectGuard(mediaURL: mediaURL))
        guard let http = response as? HTTPURLResponse, SubtitleFetchPolicy.isAcceptableStatus(http.statusCode) else {
            throw SubtitleFetchError.badStatus
        }
        if http.expectedContentLength > Int64(SubtitleFetchPolicy.maxBytes) { throw SubtitleFetchError.tooLarge }
        var data = Data()
        for try await byte in bytes {
            guard SubtitleFetchPolicy.canAccept(currentBytes: data.count) else { throw SubtitleFetchError.tooLarge }
            data.append(byte)
        }
        guard let text = String(data: data, encoding: .utf8) else { throw SubtitleFetchError.notText }
        return text
    }

    private final class RedirectGuard: NSObject, URLSessionTaskDelegate, @unchecked Sendable {
        let mediaURL: URL
        private var hops = 0
        init(mediaURL: URL) { self.mediaURL = mediaURL }
        func urlSession(
            _ session: URLSession, task: URLSessionTask, willPerformHTTPRedirection response: HTTPURLResponse,
            newRequest request: URLRequest, completionHandler: @escaping (URLRequest?) -> Void
        ) {
            hops += 1
            guard let from = response.url, let to = request.url,
                  SubtitleFetchPolicy.isRedirectAllowed(from: from, to: to, mediaURL: mediaURL, hops: hops)
            else { completionHandler(nil); return }
            completionHandler(request)
        }
    }
}
