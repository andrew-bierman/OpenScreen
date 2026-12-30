import Foundation
#if canImport(FoundationNetworking)
import FoundationNetworking
#endif

/// Ephemeral, strictly in-memory LRU + TTL cache for parsed HLS master playlists.
/// Coalesces concurrent fetches for the same URL and never writes signed links to disk.
public actor HLSManifestCache {
    public static let shared = HLSManifestCache()

    private struct Entry {
        let variants: [HLSVariant]
        let expiresAt: ContinuousClock.Instant
        var lastAccess: ContinuousClock.Instant
    }

    private let clock = ContinuousClock()
    private let ttl: Duration
    private let maxEntries: Int
    private let fetcher: @Sendable (URL) async -> [HLSVariant]
    private var entries: [URL: Entry] = [:]
    private var inFlight: [URL: Task<[HLSVariant], Never>] = [:]
    private var generation: UInt64 = 0

    public init(
        ttl: Duration = .seconds(60),
        maxEntries: Int = 32,
        fetcher: (@Sendable (URL) async -> [HLSVariant])? = nil
    ) {
        self.ttl = ttl
        self.maxEntries = max(1, maxEntries)
        self.fetcher = fetcher ?? { url in
            await HLSManifest.fetchVariantsUncached(from: url)
        }
    }

    public func variants(for url: URL) async -> [HLSVariant] {
        guard SafeURL.isNetworkMedia(url) else { return [] }
        let now = clock.now
        if var cached = entries[url] {
            if cached.expiresAt > now {
                cached.lastAccess = now
                entries[url] = cached
                return cached.variants
            }
            entries.removeValue(forKey: url)
        }

        if let existingTask = inFlight[url] {
            return await existingTask.value
        }

        let capturedGeneration = generation
        let fetch = fetcher
        let task = Task<[HLSVariant], Never> {
            await fetch(url)
        }
        inFlight[url] = task
        let result = await task.value

        if generation == capturedGeneration {
            inFlight.removeValue(forKey: url)
            if !result.isEmpty {
                store(result, for: url, at: clock.now)
            }
        }
        return result
    }

    public func clear() {
        generation &+= 1
        entries.removeAll()
        for task in inFlight.values {
            task.cancel()
        }
        inFlight.removeAll()
    }

    private func store(_ variants: [HLSVariant], for url: URL, at now: ContinuousClock.Instant) {
        entries[url] = Entry(variants: variants, expiresAt: now.advanced(by: ttl), lastAccess: now)
        guard entries.count > maxEntries else { return }

        // Prune expired entries in place and track the oldest valid entry in one pass.
        var expiredKeys: [URL] = []
        var oldestKey: URL?
        var oldestAccess: ContinuousClock.Instant?
        for (key, entry) in entries {
            if entry.expiresAt <= now {
                expiredKeys.append(key)
            } else if oldestAccess == nil || entry.lastAccess < oldestAccess! {
                oldestAccess = entry.lastAccess
                oldestKey = key
            }
        }
        for key in expiredKeys {
            entries.removeValue(forKey: key)
        }
        if entries.count > maxEntries, let oldestKey {
            entries.removeValue(forKey: oldestKey)
        }
        while entries.count > maxEntries {
            if let lruKey = entries.min(by: { $0.value.lastAccess < $1.value.lastAccess })?.key {
                entries.removeValue(forKey: lruKey)
            } else {
                break
            }
        }
    }
}

extension HLSManifest {
    /// Shared ephemeral session reusing connection pools without persisting caches, cookies, or credentials.
    private static let sharedSession: URLSession = URLSession(configuration: fetchConfiguration())

    /// Media links are signed, session-only data and can come from private tabs. The manifest request
    /// therefore keeps no cache, cookies or credentials on disk, unlike `URLSession.shared`.
    static func fetchConfiguration() -> URLSessionConfiguration {
        let configuration = URLSessionConfiguration.ephemeral
        configuration.urlCache = nil
        configuration.urlCredentialStorage = nil
        configuration.timeoutIntervalForRequest = 15
        // The request timeout resets on every byte, so an endless response needs a total limit.
        configuration.timeoutIntervalForResource = 20
        return configuration
    }

    /// The variants of the master playlist at `url`, or none when it cannot be read.
    /// Pass `allowCache: false` for private-browsing streams so signed links never enter the in-memory cache.
    public static func fetchVariants(from url: URL, allowCache: Bool = true) async -> [HLSVariant] {
        if allowCache {
            return await HLSManifestCache.shared.variants(for: url)
        }
        return await fetchVariantsUncached(from: url)
    }

    /// Clears the in-memory session cache (e.g., when closing private playback).
    public static func clearCache() async {
        await HLSManifestCache.shared.clear()
    }

    static func fetchVariantsUncached(from url: URL) async -> [HLSVariant] {
        await fetchVariants(from: url, using: sharedSession)
    }

    static func fetchVariants(from url: URL, configuration: URLSessionConfiguration) async -> [HLSVariant] {
        guard SafeURL.isNetworkMedia(url) else { return [] }
        let session = URLSession(configuration: configuration)
        defer { session.finishTasksAndInvalidate() }
        return await fetchVariants(from: url, using: session)
    }

    private static func fetchVariants(from url: URL, using session: URLSession) async -> [HLSVariant] {
        guard SafeURL.isNetworkMedia(url) else { return [] }
        guard let (data, response) = try? await session.data(for: URLRequest(url: url)),
              data.count <= 2_000_000 else { return [] }
        if let http = response as? HTTPURLResponse, !(200..<300).contains(http.statusCode) { return [] }
        let baseURL = response.url ?? url
        guard SafeURL.isNetworkMedia(baseURL), let text = String(data: data, encoding: .utf8) else { return [] }
        return variants(in: text, relativeTo: baseURL)
    }
}
