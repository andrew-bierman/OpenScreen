import Foundation
import Testing
@testable import CastCore

@Suite("CastCore boundary and edge cases")
struct BoundaryEdgeCaseTests {
    private let pageURL = URL(string: "https://example.org/watch")!
    private let streamURL = URL(string: "https://cdn.example.org/video/master.m3u8")!

    // MARK: - ReceiverWireLimit

    @Test func receiverWireLimitEnforcesExactEnvelopeBudget() {
        let budget = ReceiverWireLimit.maximum - ReceiverWireLimit.envelopeReserve
        let baseTitle = "Stream"
        let baseSubtitleURL = URL(string: "https://cdn.example.org/sub.vtt")!
        // Build a command with 15 subtitles and pad the 16th subtitle's label to hit `budget` exactly.
        let fixedSubtitles = (0..<15).map { idx in
            ReceiverSubtitle(url: baseSubtitleURL, language: "en", label: "Track \(idx)-\(String(repeating: "a", count: 800))", format: "vtt")
        }
        let probeCommand = ReceiverCommand.load(
            streamURL,
            title: baseTitle,
            subtitles: fixedSubtitles + [ReceiverSubtitle(url: baseSubtitleURL, language: "en", label: "", format: "vtt")]
        )
        guard let probeSize = ReceiverWireLimit.encodedSize(of: probeCommand) else {
            Issue.record("Expected valid probe command to encode")
            return
        }
        let remaining = budget - probeSize
        #expect(remaining >= 0, "Probe command already exceeded budget: \(probeSize) > \(budget)")

        let fittingCommand = ReceiverCommand.load(
            streamURL,
            title: baseTitle,
            subtitles: fixedSubtitles + [
                ReceiverSubtitle(url: baseSubtitleURL, language: "en", label: String(repeating: "x", count: remaining), format: "vtt")
            ]
        )
        #expect(ReceiverWireLimit.encodedSize(of: fittingCommand) == budget)
        #expect(ReceiverWireLimit.fits(fittingCommand))

        let oversizedCommand = ReceiverCommand.load(
            streamURL,
            title: baseTitle,
            subtitles: fixedSubtitles + [
                ReceiverSubtitle(url: baseSubtitleURL, language: "en", label: String(repeating: "x", count: remaining + 1), format: "vtt")
            ]
        )
        #expect(ReceiverWireLimit.encodedSize(of: oversizedCommand) == budget + 1)
        #expect(!ReceiverWireLimit.fits(oversizedCommand))
    }

    @Test func receiverWireLimitRejectsInvalidAndMalformedCommands() throws {
        // Non-finite seek values cannot be JSON-encoded and are invalid.
        #expect(ReceiverWireLimit.encodedSize(of: .seek(.nan)) == nil)
        #expect(!ReceiverWireLimit.fits(.seek(.nan)))
        #expect(ReceiverWireLimit.encodedSize(of: .seek(.infinity)) == nil)
        #expect(!ReceiverWireLimit.fits(.seek(.infinity)))
        #expect(!ReceiverWireLimit.fits(.seek(-0.1)))
        #expect(!ReceiverWireLimit.fits(.seek(31_536_001)))
        #expect(ReceiverWireLimit.fits(.seek(0)))
        #expect(ReceiverWireLimit.fits(.seek(31_536_000)))

        // Non-network URLs fail validation even when small.
        let fileURL = URL(string: "file:///tmp/local.mp4")!
        #expect(ReceiverWireLimit.encodedSize(of: .load(fileURL, title: "Local")) != nil)
        #expect(!ReceiverWireLimit.fits(.load(fileURL, title: "Local")))
        #expect(!ReceiverWireLimit.fits(.addView(fileURL, title: "Local")))

        // Title UTF-8 byte boundary (2048 allowed, 2049 rejected — including multi-byte characters).
        let exactTitle = String(repeating: "a", count: 2048)
        let overTitle = String(repeating: "a", count: 2049)
        let emojiOverTitle = String(repeating: "🎬", count: 513) // 513 * 4 = 2052 UTF-8 bytes
        #expect(ReceiverWireLimit.fits(.load(streamURL, title: exactTitle)))
        #expect(!ReceiverWireLimit.fits(.load(streamURL, title: overTitle)))
        #expect(!ReceiverWireLimit.fits(.load(streamURL, title: emojiOverTitle)))

        // Subtitle count and index boundaries (max 16).
        let subURL = URL(string: "https://cdn.example.org/sub.vtt")!
        let sixteenSubs = (0..<16).map { ReceiverSubtitle(url: subURL, language: "en", label: "S\($0)", format: "vtt") }
        let seventeenSubs = sixteenSubs + [ReceiverSubtitle(url: subURL, language: "en", label: "S16", format: "vtt")]
        #expect(ReceiverWireLimit.fits(.load(streamURL, title: "OK", subtitles: sixteenSubs)))
        #expect(!ReceiverWireLimit.fits(.load(streamURL, title: "Too many", subtitles: seventeenSubs)))

        let itemID = UUID()
        #expect(ReceiverWireLimit.fits(.selectSubtitle(nil, itemID: itemID)))
        #expect(ReceiverWireLimit.fits(.selectSubtitle(15, itemID: itemID)))
        #expect(!ReceiverWireLimit.fits(.selectSubtitle(-1, itemID: itemID)))
        #expect(!ReceiverWireLimit.fits(.selectSubtitle(16, itemID: itemID)))

        // Malformed JSON payloads fail decoding.
        let decoder = JSONDecoder()
        for raw in ["{}", "{\"play\":{},\"pause\":{}}", "{\"unknown\":{}}", "{\"seek\":{\"_0\":\"not-a-number\"}}"] {
            let data = Data(raw.utf8)
            #expect(throws: DecodingError.self) {
                _ = try decoder.decode(ReceiverCommand.self, from: data)
            }
        }
    }

    // MARK: - HLSManifestCache

    @Test func cacheCoalescesManyConcurrentCallersAndIsolatesDistinctURLs() async {
        let counter = KeyedFetchCounter()
        let urlA = URL(string: "https://manifest.example.org/concurrent/a.m3u8")!
        let urlB = URL(string: "https://manifest.example.org/concurrent/b.m3u8")!
        let cache = HLSManifestCache(ttl: .seconds(60), maxEntries: 8) { url in
            await counter.increment(for: url)
            try? await Task.sleep(for: .milliseconds(30))
            return [HLSVariant(url: url, height: 720, bandwidth: 1_500_000)]
        }

        await withTaskGroup(of: [HLSVariant].self) { group in
            for _ in 0..<8 {
                group.addTask { await cache.variants(for: urlA) }
            }
            for _ in 0..<4 {
                group.addTask { await cache.variants(for: urlB) }
            }
            var count = 0
            for await variants in group {
                #expect(variants.count == 1)
                count += 1
            }
            #expect(count == 12)
        }

        #expect(await counter.count(for: urlA) == 1)
        #expect(await counter.count(for: urlB) == 1)
    }

    @Test func cacheClearDuringInFlightPreventsStaleStoreAndNonNetworkURLsSkipFetch() async {
        let counter = KeyedFetchCounter()
        let url = URL(string: "https://manifest.example.org/inflight/master.m3u8")!
        let fileURL = URL(string: "file:///tmp/master.m3u8")!
        let cache = HLSManifestCache(ttl: .seconds(60), maxEntries: 8) { requested in
            await counter.increment(for: requested)
            try? await Task.sleep(for: .milliseconds(50))
            return [HLSVariant(url: requested, height: 1080, bandwidth: 3_000_000)]
        }

        #expect(await cache.variants(for: fileURL).isEmpty)
        #expect(await counter.count(for: fileURL) == 0)

        let inFlightTask = Task { await cache.variants(for: url) }
        // Clear only once the fetch has started, however busy the runner is.
        while await counter.count(for: url) == 0 { await Task.yield() }
        await cache.clear()
        _ = await inFlightTask.value

        // Because clear() bumped generation, the next call must refetch rather than reading a stale entry.
        let fresh = await cache.variants(for: url)
        #expect(fresh.count == 1)
        #expect(await counter.count(for: url) == 2)
    }

    @Test func cacheClampsZeroCapacityAndPrunesExpiredBeforeEvictingValidLRU() async {
        let counter = KeyedFetchCounter()
        let u1 = URL(string: "https://manifest.example.org/clamp/1.m3u8")!
        let u2 = URL(string: "https://manifest.example.org/clamp/2.m3u8")!

        // maxEntries: 0 is clamped to 1.
        let singleCache = HLSManifestCache(ttl: .seconds(60), maxEntries: 0) { url in
            await counter.increment(for: url)
            return [HLSVariant(url: url, height: 480, bandwidth: 800_000)]
        }
        _ = await singleCache.variants(for: u1)
        _ = await singleCache.variants(for: u2)
        _ = await singleCache.variants(for: u2)
        #expect(await counter.count(for: u2) == 1)
        _ = await singleCache.variants(for: u1)
        #expect(await counter.count(for: u1) == 2)

        // An expired entry is pruned before a valid one, even when the expired one was used more recently.
        let ttlCounter = KeyedFetchCounter()
        let u3 = URL(string: "https://manifest.example.org/prune/3.m3u8")!
        let pruneCache = HLSManifestCache(ttl: .seconds(2), maxEntries: 2) { url in
            await ttlCounter.increment(for: url)
            return [HLSVariant(url: url, height: 720, bandwidth: 1_200_000)]
        }
        _ = await pruneCache.variants(for: u1)
        try? await Task.sleep(for: .milliseconds(1_200))
        _ = await pruneCache.variants(for: u2)
        _ = await pruneCache.variants(for: u1) // u2 is now the least recently used.
        try? await Task.sleep(for: .milliseconds(1_200))
        _ = await pruneCache.variants(for: u3) // u1 has expired; u2 has not.
        _ = await pruneCache.variants(for: u2)
        #expect(await ttlCounter.count(for: u2) == 1)
    }

    // MARK: - MediaCandidateFilter

    @Test func mediaCandidateFilterHandlesEmptyUnknownAndTieBreaking() throws {
        #expect(MediaCandidateFilter.apply(to: []).isEmpty)
        #expect(MediaCandidateFilter.availableFilters(for: []) == [.all])

        let unknownA = try MediaCandidate(
            url: URL(string: "https://cdn.example.org/a.bin")!,
            pageURL: pageURL,
            title: "Unknown A",
            kind: .unknown
        )
        let unknownB = try MediaCandidate(
            url: URL(string: "https://cdn.example.org/b.bin")!,
            pageURL: pageURL,
            title: "Unknown B",
            kind: .unknown
        )
        let dash = try MediaCandidate(
            url: URL(string: "https://cdn.example.org/stream.mpd")!,
            pageURL: pageURL,
            title: "DASH Stream",
            kind: .dash
        )
        let progressive = try MediaCandidate(
            url: URL(string: "https://cdn.example.org/clip.mp4")!,
            pageURL: pageURL,
            title: "MP4 Stream",
            kind: .progressive
        )
        let hls = try MediaCandidate(
            url: URL(string: "https://cdn.example.org/master.m3u8")!,
            pageURL: pageURL,
            title: "HLS Stream",
            kind: .hls
        )

        #expect(MediaCandidateFilter.availableFilters(for: [unknownA]) == [.all])
        #expect(MediaCandidateFilter.availableFilters(for: [dash, unknownA, progressive, hls]) == [.all, .hls, .progressive, .dash])

        // With nil height, highestQuality ranks .hls > .progressive > .dash > .unknown, preserving offset on ties.
        let sorted = MediaCandidateFilter.apply(
            to: [unknownA, dash, unknownB, progressive, hls],
            sort: .highestQuality
        )
        #expect(sorted == [hls, progressive, dash, unknownA, unknownB])

        // Combined kind + query + sort.
        let filtered = MediaCandidateFilter.apply(
            to: [unknownA, dash, progressive, hls],
            query: " \n stream \t ",
            kind: .hls,
            sort: .highestQuality
        )
        #expect(filtered == [hls])
    }
}

private actor KeyedFetchCounter {
    private var counts: [URL: Int] = [:]

    func increment(for url: URL) {
        counts[url, default: 0] += 1
    }

    func count(for url: URL) -> Int {
        counts[url, default: 0]
    }
}
