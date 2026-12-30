import Foundation
#if canImport(FoundationNetworking)
import FoundationNetworking
#endif
#if canImport(Darwin)
import Darwin
#elseif canImport(Glibc)
import Glibc
#endif

/// Resolves a host name to numeric address strings. Injectable for tests.
public typealias SubtitleHostResolver = @Sendable (String) async throws -> [String]

/// Limits and host rules for fetching subtitle files from a signed URL.
/// Signed URLs are never logged or included in errors; use `SafeURL.display`.
///
/// Subtitles require https. Host names are resolved before the first request and before
/// every redirect, and every returned address must be public. The connected peer address is
/// checked afterwards as defence in depth. This is not airtight: DNS rebinding between the
/// check and the connection (a second lookup returning a different address) is not fully
/// excluded, and the peer check can only discard the body after the connection was made.
public enum SubtitleFetchPolicy {
    public static let maxBytes = 2_000_000
    public static let requestTimeout: TimeInterval = 10
    public static let resourceTimeout: TimeInterval = 20
    public static let resolveTimeout: TimeInterval = 5
    public static let maxRedirects = 3
    /// Maximum subtitle tracks carried by one receiver command.
    public static let maxTracksPerCommand = 16

    /// Lexical check: https to a host that is not an internal literal or reserved name.
    public static func isFetchable(_ url: URL) -> Bool {
        guard SafeURL.isNetworkMedia(url), isScheme(url.scheme, equalToASCII: "https"),
              let host = normalizedHost(url) else { return false }
        return isPublicHost(host)
    }

    /// Re-applied on every redirect hop. `hops` counts this redirect (first redirect is 1).
    public static func isRedirectAllowed(from current: URL, to next: URL, hops: Int) -> Bool {
        hops <= maxRedirects && isFetchable(next)
            && !(isScheme(current.scheme, equalToASCII: "https") && isScheme(next.scheme, equalToASCII: "http"))
    }

    private static func isScheme(_ scheme: String?, equalToASCII lowercased: StaticString) -> Bool {
        guard let scheme else { return false }
        let expectedCount = lowercased.utf8CodeUnitCount
        guard scheme.utf8.count == expectedCount else { return false }
        return lowercased.withUTF8Buffer { expected in
            var index = 0
            for byte in scheme.utf8 {
                let folded = (byte >= 65 && byte <= 90) ? byte &+ 32 : byte
                if folded != expected[index] { return false }
                index &+= 1
            }
            return true
        }
    }

    /// Lexical check plus name resolution: every resolved address must be a numeric literal
    /// and public. The lookup is bounded by `timeout` even if the resolver never returns.
    public static func isFetchable(
        _ url: URL, resolver: @escaping SubtitleHostResolver, timeout: TimeInterval = resolveTimeout
    ) async -> Bool {
        guard isFetchable(url), let host = normalizedHost(url) else { return false }
        if isIPLiteral(host) { return true }
        guard let addresses = try? await SubtitleFetcher.resolve(host, with: resolver, timeout: timeout),
              !addresses.isEmpty else { return false }
        return addresses.allSatisfy { isStrictNumericAddress($0) && isPublicHost($0) }
    }

    /// True only for strict IPv4 dotted-quad or IPv6 text (optional `%zone`), never a name.
    static func isStrictNumericAddress(_ text: String) -> Bool {
        if text.contains(":") {
            let bare = text.split(separator: "%", maxSplits: 1).first.map(String.init) ?? text
            var a6 = in6_addr()
            return inet_pton(AF_INET6, bare, &a6) == 1
        }
        var a4 = in_addr()
        return inet_pton(AF_INET, text, &a4) == 1
    }

    /// Streaming byte cap helper: true when `current + incoming` still fits.
    public static func canAccept(currentBytes: Int, adding incoming: Int = 1) -> Bool {
        currentBytes >= 0 && incoming >= 0 && currentBytes <= maxBytes - incoming
    }

    public static func isAcceptableStatus(_ status: Int) -> Bool { status == 200 }

    public static func isIPLiteral(_ host: String) -> Bool {
        var bare = host
        if bare.hasPrefix("["), bare.hasSuffix("]") { bare = String(bare.dropFirst().dropLast()) }
        if bare.contains(":") { return true }
        var v4 = in_addr()
        return inet_aton(bare, &v4) != 0
    }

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
        guard !host.isEmpty, host.unicodeScalars.allSatisfy(\.isASCII) else { return false }
        if host.contains(":") {
            let bare = host.split(separator: "%", maxSplits: 1).first.map(String.init) ?? host
            var addr = in6_addr()
            guard inet_pton(AF_INET6, bare, &addr) == 1 else { return false }
            return withUnsafeBytes(of: &addr) { isPublicIPv6($0) }
        }
        var v4 = in_addr()
        if inet_aton(host, &v4) != 0 {   // also covers legacy forms such as 127.1 and 2130706433
            let value = UInt32(bigEndian: v4.s_addr)
            return isPublicIPv4(UInt8(value >> 24), UInt8((value >> 16) & 255), UInt8((value >> 8) & 255), UInt8(value & 255))
        }
        var allNumericLike = true
        var firstByte: UInt8 = 0
        var hasDot = false
        for byte in host.utf8 {
            if firstByte == 0 { firstByte = byte }
            let isLowerAlpha = byte >= 97 && byte <= 122   // 'a'...'z'
            let isDigit = byte >= 48 && byte <= 57         // '0'...'9'
            let isDot = byte == 46                         // '.'
            let isDashOrUnderscore = byte == 45 || byte == 95
            guard isLowerAlpha || isDigit || isDot || isDashOrUnderscore else { return false }
            if isDot { hasDot = true }
            if allNumericLike && !isDigit && !isDot && byte != 120 { // 'x'
                allNumericLike = false
            }
        }
        if allNumericLike && firstByte >= 48 && firstByte <= 57 { return false }
        for index in reservedSuffixes.indices {
            if host == reservedSuffixes[index] || host.hasSuffix(reservedDotSuffixes[index]) { return false }
        }
        return hasDot
    }

    static let reservedSuffixes = [
        "localhost", "local", "localdomain", "home", "corp", "intranet", "private", "lan", "internal",
        "home.arpa", "fritz.box",
    ]

    private static let reservedDotSuffixes = reservedSuffixes.map { "." + $0 }

    static func isPublicIPv4(_ a: UInt8, _ b: UInt8, _ c: UInt8, _ d: UInt8) -> Bool {
        switch (a, b) {
        case (0, _), (10, _), (127, _): return false
        case (100, 64...127): return false
        case (169, 254): return false
        case (172, 16...31): return false
        case (192, 168): return false
        case (192, 0) where c == 0 || c == 2: return false
        case (192, 88) where c == 99: return false
        case (192, 31) where c == 196: return false
        case (192, 52) where c == 193: return false
        case (192, 175) where c == 48: return false
        case (198, 51) where c == 100: return false
        case (203, 0) where c == 113: return false
        case (198, 18...19): return false
        case (224...255, _): return false
        default: return true
        }
    }

    static func isPublicIPv6(_ b: [UInt8]) -> Bool {
        b.withUnsafeBytes { isPublicIPv6($0) }
    }

    private static func isAllZero(_ b: UnsafeRawBufferPointer, range: Range<Int>) -> Bool {
        for index in range where b[index] != 0 { return false }
        return true
    }

    static func isPublicIPv6(_ b: UnsafeRawBufferPointer) -> Bool {
        guard b.count == 16 else { return false }
        if isAllZero(b, range: 0..<16) { return false }                                        // ::
        if isAllZero(b, range: 0..<15) && b[15] == 1 { return false }                          // ::1
        if b[0] == 0xfe && (b[1] & 0xc0) == 0x80 { return false }                              // fe80::/10
        if (b[0] & 0xfe) == 0xfc { return false }                                              // fc00::/7
        if b[0] == 0xff { return false }                                                       // multicast
        if b[0] == 0xfe && (b[1] & 0xc0) == 0xc0 { return false }                              // fec0::/10 site-local
        if b[0] == 0x20 && b[1] == 0x01 && b[2] == 0 && b[3] == 0 { return false }             // 2001::/32 Teredo
        if b[0] == 0x20 && b[1] == 0x01 && b[2] == 0x0d && b[3] == 0xb8 { return false }       // 2001:db8::/32
        if b[0] == 0 && b[1] == 0x64 && b[2] == 0xff && b[3] == 0x9b && b[4] == 0 && b[5] == 1 { return false } // 64:ff9b:1::/48
        if b[0] == 0x01 && isAllZero(b, range: 1..<8) { return false }                         // 100::/64
        if b[0] == 0x20 && b[1] == 0x01 && b[2] == 0 && (b[3] & 0xf0) == 0x10 { return false } // 2001:10::/28
        if b[0] == 0x26 && b[1] == 0x20 && b[2] == 0 && b[3] == 0x4f && b[4] == 0x80 && b[5] == 0 { return false } // 2620:4f:8000::/48
        let mapped = isAllZero(b, range: 0..<10) && b[10] == 0xff && b[11] == 0xff             // ::ffff:a.b.c.d
        let compatible = isAllZero(b, range: 0..<12)                                           // ::a.b.c.d
        let nat64 = b[0] == 0 && b[1] == 0x64 && b[2] == 0xff && b[3] == 0x9b && isAllZero(b, range: 4..<12)
        if mapped || compatible || nat64 { return isPublicIPv4(b[12], b[13], b[14], b[15]) }
        if b[0] == 0x20 && b[1] == 0x02 { return isPublicIPv4(b[2], b[3], b[4], b[5]) }        // 6to4
        return true
    }

    /// Drops trailing tracks until at most `maxCount` remain and `fits` accepts the result.
    /// `fits` should report whether the full encoded command is within the wire limit.
    public static func trimmed(
        _ subtitles: [ReceiverSubtitle],
        maxCount: Int = maxTracksPerCommand,
        fits: ([ReceiverSubtitle]) -> Bool
    ) -> [ReceiverSubtitle] {
        let limit = min(subtitles.count, max(0, maxCount))
        guard limit > 0 else { return [] }
        let capped = Array(subtitles.prefix(limit))
        if fits(capped) { return capped }
        var low = 0
        var high = limit - 1
        while low < high {
            let mid = (low + high + 1) / 2
            if fits(Array(capped.prefix(mid))) {
                low = mid
            } else {
                high = mid - 1
            }
        }
        return low == 0 ? [] : Array(capped.prefix(low))
    }
}


public enum SubtitleFetchError: Error, Equatable, Sendable {
    case blockedHost, badStatus, tooLarge, notText, network, resolutionFailed
}

/// Resumes a continuation exactly once, even if the result arrives before the continuation is stored.
final class ResumeOnce<T: Sendable>: @unchecked Sendable {
    private let lock = NSLock()
    private var continuation: CheckedContinuation<T, Error>?
    private var pending: Result<T, Error>?
    private var done = false
    func set(_ c: CheckedContinuation<T, Error>) {
        lock.lock()
        if let pending { lock.unlock(); c.resume(with: pending); return }
        continuation = c; lock.unlock()
    }
    func resume(with result: Result<T, Error>) {
        lock.lock()
        if done { lock.unlock(); return }
        done = true
        if let c = continuation { continuation = nil; lock.unlock(); c.resume(with: result) }
        else { pending = result; lock.unlock() }
    }
}

/// Fetches subtitle text under `SubtitleFetchPolicy`. Thrown errors never carry a URL.
///
/// Connections bypass system proxies (`connectionProxyDictionary = [:]`) on purpose so the local
/// resolver check and the peer-address check describe the real connection. Behind a system
/// proxy that therefore means the proxy is not used for subtitle fetches.
public enum SubtitleFetcher {
    /// Resolves with getaddrinfo on a bounded pool (at most 4 lookups at once, coalesced per host).
    public static let systemResolver: SubtitleHostResolver = { host in
        let once = ResumeOnce<[String]>()
        return try await withTaskCancellationHandler {
            try await withCheckedThrowingContinuation { (c: CheckedContinuation<[String], Error>) in
                once.set(c)
                ResolverGate.shared.submit(host, once)
            }
        } onCancel: { once.resume(with: .failure(CancellationError())) }
    }

    /// Runs `resolver` unstructured so a resolver that ignores cancellation cannot hang the caller.
    static func resolve(_ host: String, with resolver: @escaping SubtitleHostResolver, timeout: TimeInterval) async throws -> [String] {
        let once = ResumeOnce<[String]>()
        return try await withTaskCancellationHandler {
            try await withCheckedThrowingContinuation { (c: CheckedContinuation<[String], Error>) in
                once.set(c)
                let worker = Task {
                    do { once.resume(with: .success(try await resolver(host))) }
                    catch { once.resume(with: .failure(error)) }
                }
                let timer = Task {
                    try? await Task.sleep(for: .seconds(timeout))
                    guard !Task.isCancelled else { return }
                    once.resume(with: .failure(SubtitleFetchError.resolutionFailed))
                    worker.cancel()
                }
                Task {
                    _ = await worker.result
                    timer.cancel()
                }
            }
        } onCancel: { once.resume(with: .failure(CancellationError())) }
    }

    private final class ResolverGate: @unchecked Sendable {
        static let shared = ResolverGate()
        static let maxConcurrent = 4
        private let queue = DispatchQueue(label: "openscreen.subtitle.resolve", qos: .utility, attributes: .concurrent)
        private let lock = NSLock()
        private var waiters: [String: [ResumeOnce<[String]>]] = [:]
        private var order: [String] = []
        private var orderHead = 0
        private var running = 0

        func submit(_ host: String, _ once: ResumeOnce<[String]>) {
            lock.lock()
            if waiters[host] != nil { waiters[host]!.append(once) }
            else { waiters[host] = [once]; order.append(host) }
            lock.unlock()
            pump()
        }

        private func pump() {
            lock.lock()
            while running < Self.maxConcurrent, orderHead < order.count {
                let host = order[orderHead]
                orderHead += 1
                if orderHead == order.count {
                    order.removeAll(keepingCapacity: true)
                    orderHead = 0
                } else if orderHead >= 32, orderHead * 2 >= order.count {
                    order.removeFirst(orderHead)
                    orderHead = 0
                }
                running += 1
                queue.async { [self] in
                    let result = Result { try SubtitleFetcher.lookup(host) }
                    lock.lock(); let all = waiters.removeValue(forKey: host) ?? []; running -= 1; lock.unlock()
                    all.forEach { $0.resume(with: result) }
                    pump()
                }
            }
            lock.unlock()
        }
    }

    static func lookup(_ host: String) throws -> [String] {
        var hints = addrinfo()
        hints.ai_family = AF_UNSPEC
        #if canImport(Glibc)
        hints.ai_socktype = Int32(SOCK_STREAM.rawValue)
        #else
        hints.ai_socktype = SOCK_STREAM
        #endif
        var head: UnsafeMutablePointer<addrinfo>?
        guard getaddrinfo(host, nil, &hints, &head) == 0, let first = head else { throw SubtitleFetchError.resolutionFailed }
        defer { freeaddrinfo(head) }
        var results: [String] = []
        var buffer = [CChar](repeating: 0, count: Int(NI_MAXHOST))
        var node: UnsafeMutablePointer<addrinfo>? = first
        while let current = node {
            let family = current.pointee.ai_family
            guard family == AF_INET || family == AF_INET6, let addr = current.pointee.ai_addr else {
                throw SubtitleFetchError.resolutionFailed
            }
            guard getnameinfo(addr, current.pointee.ai_addrlen, &buffer, socklen_t(buffer.count), nil, 0, NI_NUMERICHOST) == 0 else {
                throw SubtitleFetchError.resolutionFailed
            }
            let length = buffer.firstIndex(of: 0) ?? buffer.count
            let decoded = buffer.withUnsafeBytes { raw in
                String(decoding: raw.prefix(length), as: UTF8.self)
            }
            results.append(decoded)
            node = current.pointee.ai_next
        }
        return results
    }

    public static func fetchText(
        from url: URL,
        resolver: @escaping SubtitleHostResolver = SubtitleFetcher.systemResolver,
        configuration: URLSessionConfiguration = .ephemeral,
        resolveTimeout: TimeInterval = SubtitleFetchPolicy.resolveTimeout
    ) async throws -> String {
        try Task.checkCancellation()
        let allowed = await SubtitleFetchPolicy.isFetchable(url, resolver: resolver, timeout: resolveTimeout)
        try Task.checkCancellation()
        guard allowed else { throw SubtitleFetchError.blockedHost }
        configuration.timeoutIntervalForRequest = SubtitleFetchPolicy.requestTimeout
        configuration.timeoutIntervalForResource = SubtitleFetchPolicy.resourceTimeout
        configuration.httpCookieStorage = nil
        configuration.urlCredentialStorage = nil
        configuration.httpShouldSetCookies = false
        configuration.connectionProxyDictionary = [:]
        let delegate = FetchDelegate(resolver: resolver, resolveTimeout: resolveTimeout)
        let session = URLSession(configuration: configuration, delegate: delegate, delegateQueue: nil)
        defer { session.invalidateAndCancel(); delegate.cancel() }
        var request = URLRequest(url: url, timeoutInterval: SubtitleFetchPolicy.requestTimeout)
        request.httpShouldHandleCookies = false
        let task = session.dataTask(with: request)
        return try await withTaskCancellationHandler {
            try await withCheckedThrowingContinuation { continuation in
                if delegate.begin(continuation, task: task) { task.resume() }
            }
        } onCancel: { delegate.cancel() }
    }

    private final class FetchDelegate: NSObject, URLSessionDataDelegate, @unchecked Sendable {
        private let resolver: SubtitleHostResolver
        private let resolveTimeout: TimeInterval
        private let lock = NSLock()
        private var continuation: CheckedContinuation<String, Error>?
        private var task: URLSessionTask?
        private var redirectTask: Task<Void, Never>?
        private var cancelled = false
        private var data = Data()
        private var failure: SubtitleFetchError?
        private var hops = 0

        init(resolver: @escaping SubtitleHostResolver, resolveTimeout: TimeInterval) {
            self.resolver = resolver; self.resolveTimeout = resolveTimeout
        }

        /// Returns false (after resuming with CancellationError) if cancellation already happened.
        func begin(_ continuation: CheckedContinuation<String, Error>, task: URLSessionTask) -> Bool {
            lock.lock()
            if cancelled { lock.unlock(); continuation.resume(throwing: CancellationError()); return false }
            self.continuation = continuation; self.task = task
            lock.unlock()
            return true
        }

        /// Safe at any time: resumes the stored continuation exactly once and cancels in-flight work.
        func cancel() {
            lock.lock()
            cancelled = true
            let c = continuation; continuation = nil
            let t = task; let r = redirectTask; redirectTask = nil
            lock.unlock()
            c?.resume(throwing: CancellationError())
            r?.cancel(); t?.cancel()
        }

        private func fail(_ error: SubtitleFetchError) {
            lock.lock(); if failure == nil { failure = error }; lock.unlock()
        }

        func urlSession(_ session: URLSession, dataTask: URLSessionDataTask, didReceive response: URLResponse,
                        completionHandler: @escaping @Sendable (URLSession.ResponseDisposition) -> Void) {
            guard let http = response as? HTTPURLResponse else { fail(.badStatus); completionHandler(.cancel); return }
            if !SubtitleFetchPolicy.isAcceptableStatus(http.statusCode) {
                fail(.badStatus); completionHandler(.cancel); return
            }
            if http.expectedContentLength > Int64(SubtitleFetchPolicy.maxBytes) {
                fail(.tooLarge); completionHandler(.cancel); return
            }
            completionHandler(.allow)
        }

        func urlSession(_ session: URLSession, dataTask: URLSessionDataTask, didReceive chunk: Data) {
            lock.lock()
            if failure == nil {
                if SubtitleFetchPolicy.canAccept(currentBytes: data.count, adding: chunk.count) {
                    data.append(chunk); lock.unlock(); return
                }
                failure = .tooLarge
            }
            lock.unlock()
            dataTask.cancel()
        }

        func urlSession(_ session: URLSession, task: URLSessionTask, willPerformHTTPRedirection response: HTTPURLResponse,
                        newRequest request: URLRequest, completionHandler: @escaping @Sendable (URLRequest?) -> Void) {
            lock.lock(); hops += 1; let hop = hops; lock.unlock()
            guard let from = response.url, let to = request.url,
                  SubtitleFetchPolicy.isRedirectAllowed(from: from, to: to, hops: hop) else {
                fail(.blockedHost); completionHandler(nil); task.cancel(); return
            }
            // Resolve before allowing the redirect; the handler is called exactly once, possibly later.
            let resolver = self.resolver, timeout = resolveTimeout
            let resolution = Task { [weak self] in
                let ok = await SubtitleFetchPolicy.isFetchable(to, resolver: resolver, timeout: timeout)
                if ok && !Task.isCancelled {
                    completionHandler(request)
                } else {
                    if !Task.isCancelled { self?.fail(.blockedHost) }
                    completionHandler(nil); task.cancel()
                }
            }
            lock.lock()
            if cancelled { lock.unlock(); resolution.cancel() } else { redirectTask = resolution; lock.unlock() }
        }

        func urlSession(_ session: URLSession, task: URLSessionTask, didFinishCollecting metrics: URLSessionTaskMetrics) {
            // Defence in depth: discard the body if the connected peer is not public, or unknown
            // for a transaction that used the network.
            for transaction in metrics.transactionMetrics {
                if let peer = transaction.remoteAddress {
                    if !SubtitleFetchPolicy.isPublicHost(peer) { fail(.blockedHost) }
                } else if transaction.resourceFetchType == .networkLoad {
                    fail(.blockedHost)
                }
            }
        }

        func urlSession(_ session: URLSession, task: URLSessionTask, didCompleteWithError error: Error?) {
            lock.lock()
            let continuation = self.continuation; self.continuation = nil
            let failure = self.failure; let body = data
            lock.unlock()
            guard let continuation else { return }
            if let failure { continuation.resume(throwing: failure) }
            else if let error {
                continuation.resume(throwing: (error as? URLError)?.code == .cancelled ? CancellationError() : SubtitleFetchError.network)
            }
            else if let text = String(data: body, encoding: .utf8) { continuation.resume(returning: text) }
            else { continuation.resume(throwing: SubtitleFetchError.notText) }
        }
    }
}
