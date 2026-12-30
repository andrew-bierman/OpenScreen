import Foundation
#if canImport(FoundationNetworking)
import FoundationNetworking
#endif
import Testing
@testable import CastCore

/// Serves canned responses by absolute URL; each test uses its own unique host.
final class StubProtocol: URLProtocol, @unchecked Sendable {
    enum Stub: Sendable {
        case body(status: Int, headers: [String: String], chunks: [Data])
        case redirect(String)
        case hang
    }
    nonisolated(unsafe) static var stubs: [String: Stub] = [:]
    static let lock = NSLock()
    static func set(_ url: String, _ stub: Stub) { lock.lock(); stubs[url] = stub; lock.unlock() }
    static func get(_ url: String) -> Stub? { lock.lock(); defer { lock.unlock() }; return stubs[url] }

    override class func canInit(with request: URLRequest) -> Bool { true }
    override class func canonicalRequest(for request: URLRequest) -> URLRequest { request }
    override func stopLoading() {}
    override func startLoading() {
        guard let url = request.url, let stub = Self.get(url.absoluteString) else {
            client?.urlProtocol(self, didFailWithError: URLError(.fileDoesNotExist)); return
        }
        switch stub {
        case .hang: return
        case .redirect(let target):
            let response = HTTPURLResponse(url: url, statusCode: 302, httpVersion: nil, headerFields: ["Location": target])!
            client?.urlProtocol(self, wasRedirectedTo: URLRequest(url: URL(string: target)!), redirectResponse: response)
        case .body(let status, let headers, let chunks):
            let response = HTTPURLResponse(url: url, statusCode: status, httpVersion: nil, headerFields: headers)!
            client?.urlProtocol(self, didReceive: response, cacheStoragePolicy: .notAllowed)
            for chunk in chunks { client?.urlProtocol(self, didLoad: chunk) }
            client?.urlProtocolDidFinishLoading(self)
        }
    }
}

extension Trait where Self == ConditionTrait {
    /// swift-corelibs-foundation traps when a `URLProtocol` reports a redirect, so these run on Apple platforms only.
    static var needsStubbedRedirects: Self {
        #if canImport(FoundationNetworking)
        .disabled("URLProtocol cannot report redirects in swift-corelibs-foundation")
        #else
        .enabled(if: true)
        #endif
    }
}

@Suite("SubtitleFetcher", .serialized)
struct SubtitleFetcherTests {
    static let publicResolver: SubtitleHostResolver = { host in
        host.hasPrefix("private-") ? ["10.0.0.5"] : ["93.184.216.34"]
    }
    func config() -> URLSessionConfiguration {
        let c = URLSessionConfiguration.ephemeral
        c.protocolClasses = [StubProtocol.self]
        return c
    }
    func fetch(_ url: String) async throws -> String {
        try await SubtitleFetcher.fetchText(from: URL(string: url)!, resolver: Self.publicResolver, configuration: config())
    }
    func expect(_ url: String, throws expected: SubtitleFetchError) async {
        do { _ = try await fetch(url); Issue.record("expected \(expected)") }
        catch let error as SubtitleFetchError { #expect(error == expected) }
        catch { Issue.record("unexpected error type") }
    }
    func ok(_ text: Data, headers: [String: String] = [:], chunk: Int = 65_536) -> StubProtocol.Stub {
        var chunks: [Data] = []
        var i = 0
        while i < text.count { chunks.append(text.subdata(in: i..<min(i + chunk, text.count))); i += chunk }
        return .body(status: 200, headers: headers, chunks: chunks)
    }

    @Test func returnsValidUTF8() async throws {
        StubProtocol.set("https://ok.example.net/a.vtt", ok(Data("WEBVTT\n\nhé".utf8)))
        #expect(try await fetch("https://ok.example.net/a.vtt") == "WEBVTT\n\nhé")
    }

    @Test func invalidUTF8IsNotText() async {
        StubProtocol.set("https://bad.example.net/a.vtt", ok(Data([0xff, 0xfe, 0xfd])))
        await expect("https://bad.example.net/a.vtt", throws: .notText)
    }

    @Test func nonOKStatusIsBadStatus() async {
        StubProtocol.set("https://s404.example.net/a.vtt", .body(status: 404, headers: [:], chunks: [Data("x".utf8)]))
        StubProtocol.set("https://s204.example.net/a.vtt", .body(status: 204, headers: [:], chunks: []))
        await expect("https://s404.example.net/a.vtt", throws: .badStatus)
        await expect("https://s204.example.net/a.vtt", throws: .badStatus)
    }

    @Test func declaredLengthOverCapIsTooLarge() async {
        StubProtocol.set("https://cl.example.net/a.vtt",
                         .body(status: 200, headers: ["Content-Length": "2000001"], chunks: [Data("x".utf8)]))
        await expect("https://cl.example.net/a.vtt", throws: .tooLarge)
    }

    @Test func chunkedBodyAtExactCapSucceedsAndOneOverThrows() async throws {
        let exact = Data(repeating: 0x61, count: 2_000_000)
        StubProtocol.set("https://cap.example.net/a.vtt", ok(exact, chunk: 7_777))
        #expect(try await fetch("https://cap.example.net/a.vtt").utf8.count == 2_000_000)
        StubProtocol.set("https://cap1.example.net/a.vtt", ok(exact + Data([0x61]), chunk: 7_777))
        await expect("https://cap1.example.net/a.vtt", throws: .tooLarge)
    }

    @Test(.needsStubbedRedirects) func redirectToPrivateLiteralFails() async {
        StubProtocol.set("https://r1.example.net/a.vtt", .redirect("https://192.168.1.1/b.vtt"))
        StubProtocol.set("https://192.168.1.1/b.vtt", ok(Data("WEBVTT".utf8)))
        await expect("https://r1.example.net/a.vtt", throws: .blockedHost)
    }

    @Test(.needsStubbedRedirects) func redirectToNameResolvingPrivateFails() async {
        StubProtocol.set("https://r2.example.net/a.vtt", .redirect("https://private-evil.example.net/b.vtt"))
        StubProtocol.set("https://private-evil.example.net/b.vtt", ok(Data("WEBVTT".utf8)))
        await expect("https://r2.example.net/a.vtt", throws: .blockedHost)
    }

    @Test(.needsStubbedRedirects) func publicRedirectIsFollowed() async throws {
        StubProtocol.set("https://r3.example.net/a.vtt", .redirect("https://r3b.example.net/b.vtt"))
        StubProtocol.set("https://r3b.example.net/b.vtt", ok(Data("WEBVTT".utf8)))
        #expect(try await fetch("https://r3.example.net/a.vtt") == "WEBVTT")
    }

    @Test(.needsStubbedRedirects) func redirectChainLongerThanThreeFails() async throws {
        for i in 0..<4 { StubProtocol.set("https://c\(i).example.net/a.vtt", .redirect("https://c\(i + 1).example.net/a.vtt")) }
        StubProtocol.set("https://c4.example.net/a.vtt", ok(Data("WEBVTT".utf8)))
        await expect("https://c0.example.net/a.vtt", throws: .blockedHost)
        // Three hops is the limit and still succeeds.
        for i in 0..<3 { StubProtocol.set("https://d\(i).example.net/a.vtt", .redirect("https://d\(i + 1).example.net/a.vtt")) }
        StubProtocol.set("https://d3.example.net/a.vtt", ok(Data("WEBVTT".utf8)))
        #expect(try await fetch("https://d0.example.net/a.vtt") == "WEBVTT")
    }

    @Test(.needsStubbedRedirects) func httpsToHTTPDowngradeFails() async {
        StubProtocol.set("https://dg.example.net/a.vtt", .redirect("http://dg.example.net/a.vtt"))
        StubProtocol.set("http://dg.example.net/a.vtt", ok(Data("WEBVTT".utf8)))
        await expect("https://dg.example.net/a.vtt", throws: .blockedHost)
    }

    @Test func nameResolvingToPrivateIsRejectedUpFront() async {
        StubProtocol.set("https://private-up.example.net/a.vtt", ok(Data("WEBVTT".utf8)))
        await expect("https://private-up.example.net/a.vtt", throws: .blockedHost)
    }

    @Test func httpAndInternalLiteralsAreRejectedWithoutRequest() async {
        await expect("http://ok.example.net/a.vtt", throws: .blockedHost)
        await expect("https://127.0.0.1/a.vtt", throws: .blockedHost)
    }

    @Test func transportErrorsAreMappedWithoutURL() async {
        // No stub registered: the protocol fails with URLError.
        do { _ = try await fetch("https://missing.example.net/secret?sig=abc"); Issue.record("expected failure") }
        catch let error as SubtitleFetchError { #expect(error == .network); #expect(!"\(error)".contains("secret")) }
        catch { Issue.record("unexpected error type") }
    }

    @Test func cancelBeforeStartDoesNotHang() async {
        StubProtocol.set("https://cb.example.net/a.vtt", ok(Data("WEBVTT".utf8)))
        let task = Task { try await fetch("https://cb.example.net/a.vtt") }
        task.cancel()
        await expectFinishes(task)
    }

    @Test func cancelMidFlightDoesNotHang() async {
        // No response is ever delivered by this stub.
        StubProtocol.set("https://cm.example.net/a.vtt", .hang)
        let task = Task { try await fetch("https://cm.example.net/a.vtt") }
        try? await Task.sleep(nanoseconds: 100_000_000)
        task.cancel()
        await expectFinishes(task)
    }

    @Test func cancelDuringResolutionDoesNotHang() async {
        let task = Task {
            try await SubtitleFetcher.fetchText(
                from: URL(string: "https://cr.example.net/a.vtt")!,
                resolver: { _ in await withCheckedContinuation { (_: CheckedContinuation<[String], Never>) in } },
                configuration: config(), resolveTimeout: 30)
        }
        try? await Task.sleep(nanoseconds: 100_000_000)
        task.cancel()
        await expectFinishes(task)
    }

    @Test(.needsStubbedRedirects) func redirectWithNeverReturningResolverIsBlocked() async {
        StubProtocol.set("https://hr.example.net/a.vtt", .redirect("https://hr-hang.example.net/b.vtt"))
        StubProtocol.set("https://hr-hang.example.net/b.vtt", ok(Data("WEBVTT".utf8)))
        let resolver: SubtitleHostResolver = { host in
            if host.hasPrefix("hr-hang") { await withCheckedContinuation { (_: CheckedContinuation<[String], Never>) in } }
            return ["93.184.216.34"]
        }
        do {
            _ = try await SubtitleFetcher.fetchText(from: URL(string: "https://hr.example.net/a.vtt")!,
                                                    resolver: resolver, configuration: config(), resolveTimeout: 0.3)
            Issue.record("expected blockedHost")
        } catch let error as SubtitleFetchError { #expect(error == .blockedHost) }
        catch { Issue.record("unexpected error type") }
    }

    /// Fails the test if the task does not finish within 5 s; accepts CancellationError or any result.
    func expectFinishes(_ task: Task<String, Error>) async {
        let finished = await withTaskGroup(of: Bool.self) { group in
            group.addTask { _ = await task.result; return true }
            group.addTask { try? await Task.sleep(nanoseconds: 5_000_000_000); return false }
            let first = await group.next() ?? false
            group.cancelAll()
            return first
        }
        #expect(finished)
    }
}
