import Foundation
#if canImport(FoundationNetworking)
import FoundationNetworking
#endif
import Testing
@testable import CastCore

private final class ManifestStub: URLProtocol {
    override class func canInit(with request: URLRequest) -> Bool { request.url?.host == "manifest.example.org" }
    override class func canonicalRequest(for request: URLRequest) -> URLRequest { request }
    override func startLoading() {
        guard let url = request.url else { return }
        let status = url.lastPathComponent == "missing.m3u8" ? 404 : 200
        let body = url.lastPathComponent == "huge.m3u8"
            ? "#EXTM3U\n#EXT-X-STREAM-INF:BANDWIDTH=1\nlow.m3u8\n" + String(repeating: "#\n", count: 1_000_001)
            : "#EXTM3U\n#EXT-X-STREAM-INF:BANDWIDTH=600000,RESOLUTION=320x180\nlow.m3u8?sig=1\n"
        let response = HTTPURLResponse(url: url, statusCode: status, httpVersion: "HTTP/1.1", headerFields: nil)!
        client?.urlProtocol(self, didReceive: response, cacheStoragePolicy: .allowed)
        client?.urlProtocol(self, didLoad: Data(body.utf8))
        client?.urlProtocolDidFinishLoading(self)
    }
    override func stopLoading() {}
}

@Suite("HLS manifest fetch")
struct HLSManifestFetchTests {
    private func variants(_ name: String) async -> [HLSVariant] {
        let configuration = HLSManifest.fetchConfiguration()
        configuration.protocolClasses = [ManifestStub.self]
        return await HLSManifest.fetchVariants(from: URL(string: "https://manifest.example.org/a/\(name)")!, configuration: configuration)
    }

    @Test func signedLinksNeverReachSharedOrPersistentStorage() {
        let configuration = HLSManifest.fetchConfiguration()
        #expect(configuration.urlCache == nil)
        #expect(configuration.urlCredentialStorage == nil)
        #expect(configuration.httpCookieStorage !== HTTPCookieStorage.shared)
        #expect(configuration.timeoutIntervalForResource <= 20)
    }

    @Test func variantsResolveAgainstTheManifestAddress() async {
        let result = await variants("master.m3u8")
        #expect(result.map(\.url.absoluteString) == ["https://manifest.example.org/a/low.m3u8?sig=1"])
        #expect(result.first?.height == 180)
    }

    @Test func errorStatusAndOversizedBodiesYieldNoVariants() async {
        #expect(await variants("missing.m3u8").isEmpty)
        #expect(await variants("huge.m3u8").isEmpty)
    }

    @Test func cacheReturnsCachedVariantsWithoutRefetching() async {
        let counter = FetchCounter()
        let url = URL(string: "https://manifest.example.org/cache/master.m3u8")!
        let sample = [HLSVariant(url: URL(string: "https://manifest.example.org/cache/720.m3u8")!, height: 720, bandwidth: 1_500_000)]
        let cache = HLSManifestCache(ttl: .seconds(60), maxEntries: 8) { _ in
            await counter.increment()
            return sample
        }

        let first = await cache.variants(for: url)
        let second = await cache.variants(for: url)
        #expect(first == sample)
        #expect(second == sample)
        #expect(await counter.value == 1)
    }

    @Test func cacheCoalescesConcurrentInFlightFetches() async {
        let counter = FetchCounter()
        let url = URL(string: "https://manifest.example.org/coalesce/master.m3u8")!
        let sample = [HLSVariant(url: URL(string: "https://manifest.example.org/coalesce/1080.m3u8")!, height: 1080, bandwidth: 4_000_000)]
        let cache = HLSManifestCache(ttl: .seconds(60), maxEntries: 8) { _ in
            await counter.increment()
            try? await Task.sleep(for: .milliseconds(40))
            return sample
        }

        async let a = cache.variants(for: url)
        async let b = cache.variants(for: url)
        async let c = cache.variants(for: url)
        let results = await [a, b, c]

        #expect(results == [sample, sample, sample])
        #expect(await counter.value == 1)
    }

    @Test func cacheExpiresEntriesAfterTTL() async {
        let counter = FetchCounter()
        let url = URL(string: "https://manifest.example.org/ttl/master.m3u8")!
        let sample = [HLSVariant(url: URL(string: "https://manifest.example.org/ttl/480.m3u8")!, height: 480, bandwidth: 800_000)]
        let cache = HLSManifestCache(ttl: .milliseconds(30), maxEntries: 8) { _ in
            await counter.increment()
            return sample
        }

        _ = await cache.variants(for: url)
        try? await Task.sleep(for: .milliseconds(50))
        _ = await cache.variants(for: url)
        #expect(await counter.value == 2)
    }

    @Test func cacheEvictsLeastRecentlyUsedWhenOverCapacity() async {
        let counter = FetchCounter()
        let u1 = URL(string: "https://manifest.example.org/lru/1.m3u8")!
        let u2 = URL(string: "https://manifest.example.org/lru/2.m3u8")!
        let u3 = URL(string: "https://manifest.example.org/lru/3.m3u8")!
        let cache = HLSManifestCache(ttl: .seconds(60), maxEntries: 2) { requested in
            await counter.increment()
            return [HLSVariant(url: requested, height: 720, bandwidth: 1_200_000)]
        }

        _ = await cache.variants(for: u1)
        _ = await cache.variants(for: u2)
        // Touch u1 so u2 becomes least-recently-used.
        _ = await cache.variants(for: u1)
        _ = await cache.variants(for: u3)
        // u1 should still hit cache; u2 should have been evicted and refetch.
        _ = await cache.variants(for: u1)
        #expect(await counter.value == 3)
        _ = await cache.variants(for: u2)
        #expect(await counter.value == 4)
    }

    @Test func cacheSkipsEmptyResultsAndClearResetsEntries() async {
        let counter = FetchCounter()
        let emptyURL = URL(string: "https://manifest.example.org/empty/master.m3u8")!
        let okURL = URL(string: "https://manifest.example.org/ok/master.m3u8")!
        let sample = [HLSVariant(url: URL(string: "https://manifest.example.org/ok/720.m3u8")!, height: 720, bandwidth: 1_500_000)]
        let cache = HLSManifestCache(ttl: .seconds(60), maxEntries: 8) { requested in
            await counter.increment()
            return requested == okURL ? sample : []
        }

        #expect(await cache.variants(for: emptyURL).isEmpty)
        #expect(await cache.variants(for: emptyURL).isEmpty)
        #expect(await counter.value == 2)

        _ = await cache.variants(for: okURL)
        _ = await cache.variants(for: okURL)
        #expect(await counter.value == 3)

        await cache.clear()
        _ = await cache.variants(for: okURL)
        #expect(await counter.value == 4)
    }
}

private actor FetchCounter {
    private(set) var value = 0
    func increment() { value += 1 }
}
