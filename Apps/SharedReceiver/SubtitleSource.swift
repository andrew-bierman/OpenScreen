import CastCore
import Foundation

/// Fetches subtitle text for both players. `SubtitleFetcher` allows only public https hosts.
/// Caches recently fetched public subtitle payloads in memory (bounded LRU + TTL with in-flight
/// request coalescing) so toggling tracks or retrying a stream avoids redundant network fetches.
@MainActor
enum SubtitleSource {
    #if DEBUG && targetEnvironment(simulator)
    /// Lets a test load captions from the fixture server on this Mac. Release and device builds do not contain it.
    static var allowsLocalFixtures = ProcessInfo.processInfo.arguments.contains("--fixture-subtitles")
    #endif

    private static let maxEntries = 16
    private static let maxCachedBytes = 512 * 1024
    private static let entryTTL: TimeInterval = 300

    private struct CacheEntry {
        let text: String
        let expiresAt: Date
    }

    private static var cache: [URL: CacheEntry] = [:]
    private static var accessOrder: [URL] = []
    private static var inFlight: [URL: Task<String, Error>] = [:]

    static func clearCache() {
        cache.removeAll()
        accessOrder.removeAll()
        for task in inFlight.values { task.cancel() }
        inFlight.removeAll()
    }

    /// Returns cached subtitle text if present and still valid before both `entryTTL`
    /// and any `SourceExpiry.declared(in:)` timestamp on the signed URL.
    static func cachedText(for url: URL, now: Date = Date()) -> String? {
        guard let entry = cache[url] else { return nil }
        if now < entry.expiresAt {
            touch(url)
            return entry.text
        }
        evict(url)
        return nil
    }

    static func text(from url: URL, isPrivate: Bool = false) async throws -> String {
        #if DEBUG && targetEnvironment(simulator)
        if allowsLocalFixtures, url.scheme == "http", url.host() == "127.0.0.1", url.port == 8765 {
            let (data, _) = try await URLSession.shared.data(from: url)
            return String(decoding: data, as: UTF8.self)
        }
        #endif

        // Private sessions never read from or write to the shared in-memory subtitle cache.
        if isPrivate {
            return try await SubtitleFetcher.fetchText(from: url)
        }

        if let cached = cachedText(for: url) {
            return cached
        }

        if let existing = inFlight[url] {
            return try await existing.value
        }

        let task = Task<String, Error> {
            try await SubtitleFetcher.fetchText(from: url)
        }
        inFlight[url] = task
        do {
            let text = try await task.value
            if inFlight[url] == task { inFlight.removeValue(forKey: url) }
            store(text, for: url, at: Date())
            return text
        } catch {
            if inFlight[url] == task { inFlight.removeValue(forKey: url) }
            throw error
        }
    }

    static func store(_ text: String, for url: URL, at now: Date = Date()) {
        guard text.utf8.count <= maxCachedBytes else { return }
        let ttlDeadline = now.addingTimeInterval(entryTTL)
        let expiresAt: Date
        if let declaredExpiry = SourceExpiry.declared(in: url) {
            guard declaredExpiry > now else { return }
            expiresAt = min(ttlDeadline, declaredExpiry)
        } else {
            expiresAt = ttlDeadline
        }
        cache[url] = CacheEntry(text: text, expiresAt: expiresAt)
        touch(url)
        while accessOrder.count > maxEntries {
            let oldest = accessOrder.removeFirst()
            cache.removeValue(forKey: oldest)
        }
    }

    private static func touch(_ url: URL) {
        if let existing = accessOrder.firstIndex(of: url) {
            accessOrder.remove(at: existing)
        }
        accessOrder.append(url)
    }

    private static func evict(_ url: URL) {
        cache.removeValue(forKey: url)
        if let existing = accessOrder.firstIndex(of: url) {
            accessOrder.remove(at: existing)
        }
    }
}
