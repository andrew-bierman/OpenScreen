import Foundation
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
}
