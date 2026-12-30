import Foundation
import Testing
@testable import CastCore

@Suite("SubtitleFetchPolicy")
struct SubtitleFetchPolicyTests {
    func u(_ s: String) -> URL { URL(string: s)! }
    let media = URL(string: "https://media.example.org/video.m3u8")!

    @Test func allowsHTTPSPublicHosts() {
        #expect(SubtitleFetchPolicy.isFetchable(u("https://cdn.example.net/a.vtt?sig=1")))
        #expect(SubtitleFetchPolicy.isFetchable(u("https://93.184.216.34/a.vtt")))
        #expect(SubtitleFetchPolicy.isFetchable(u("https://[2606:4700::1111]/a.vtt")))
        #expect(SubtitleFetchPolicy.isFetchable(u("https://[::ffff:93.184.216.34]/a.vtt")))
    }

    @Test func requiresHTTPSEvenForTheMediaHost() {
        #expect(!SubtitleFetchPolicy.isFetchable(u("http://media.example.org/a.vtt")))
        #expect(!SubtitleFetchPolicy.isFetchable(u("ftp://cdn.example.net/a.vtt")))
        #expect(!SubtitleFetchPolicy.isFetchable(u("https://user:pw@cdn.example.net/a.vtt")))
    }

    @Test(arguments: [
        "https://localhost/a.vtt", "https://127.0.0.1/a.vtt", "https://127.1/a.vtt", "https://2130706433/a.vtt",
        "https://0x7f.0.0.1/a.vtt", "https://0.0.0.0/a.vtt", "https://10.0.0.5/a.vtt", "https://172.16.0.1/a.vtt",
        "https://172.31.255.255/a.vtt", "https://192.168.1.1/a.vtt", "https://169.254.169.254/a.vtt",
        "https://100.64.0.1/a.vtt", "https://100.127.255.255/a.vtt", "https://224.0.0.1/a.vtt",
        "https://198.18.0.1/a.vtt", "https://198.19.255.255/a.vtt", "https://198.51.100.7/a.vtt",
        "https://203.0.113.9/a.vtt", "https://192.0.0.8/a.vtt", "https://192.0.2.1/a.vtt", "https://192.88.99.1/a.vtt",
        "https://tv.local/a.vtt", "https://tv.local./a.vtt", "https://nas/a.vtt", "https://x.localhost/a.vtt",
        "https://a.localdomain/a.vtt", "https://a.home/a.vtt", "https://a.corp/a.vtt", "https://a.intranet/a.vtt",
        "https://a.private/a.vtt", "https://a.lan/a.vtt", "https://a.internal/a.vtt", "https://fritz.box/a.vtt",
        "https://x.fritz.box/a.vtt", "https://router.home.arpa/a.vtt",
        "https://[::1]/a.vtt", "https://[::]/a.vtt", "https://[fe80::1]/a.vtt", "https://[fc00::1]/a.vtt",
        "https://[fd12:3456::1]/a.vtt", "https://[ff02::1]/a.vtt",
        "https://[::ffff:127.0.0.1]/a.vtt", "https://[::ffff:10.1.2.3]/a.vtt", "https://[::ffff:c0a8:0101]/a.vtt",
        "https://[64:ff9b::7f00:1]/a.vtt", "https://[2002:7f00:1::]/a.vtt",
        "https://[2001::1]/a.vtt", "https://[2001:0:4136:e378::1]/a.vtt", "https://[64:ff9b:1::1]/a.vtt",
        "https://[100::1]/a.vtt", "https://[2001:db8::1]/a.vtt",
        "https://192.31.196.1/a.vtt", "https://192.52.193.1/a.vtt", "https://192.175.48.1/a.vtt",
        "https://[2001:10::1]/a.vtt", "https://[2001:1f::1]/a.vtt", "https://[2620:4f:8000::1]/a.vtt",
        "https://[::ffff:127.0.0.1]/a.vtt", "https://[fe80::1%25en0]/a.vtt", "https://[::1%25lo0]/a.vtt",
        "https://bad_host!.example.org/a.vtt",
    ])
    func rejectsInternalHosts(_ raw: String) {
        guard let url = URL(string: raw) else { return }   // unparseable is also rejected
        #expect(!SubtitleFetchPolicy.isFetchable(url))
    }

    @Test(arguments: [
        "https://172.15.0.1/a.vtt", "https://172.32.0.1/a.vtt", "https://100.63.0.1/a.vtt",
        "https://100.128.0.1/a.vtt", "https://198.17.0.1/a.vtt", "https://198.20.0.1/a.vtt",
        "https://198.51.101.1/a.vtt", "https://192.31.197.1/a.vtt", "https://[2001:20::1]/a.vtt", "https://[2620:4f:8001::1]/a.vtt", "https://203.0.114.1/a.vtt", "https://192.0.1.1/a.vtt",
        "https://[2001:4860:4860::8888]/a.vtt", "https://[2001:1::1]/a.vtt",
    ])
    func allowsBoundaryNeighbours(_ raw: String) {
        #expect(SubtitleFetchPolicy.isFetchable(u(raw)))
    }

    @Test func nonASCIIHostsAreRejected() {
        // URL normally punycodes IDNs; the host check still refuses raw non-ASCII scalars.
        #expect(!SubtitleFetchPolicy.isPublicHost("b\u{00FC}cher.example.org"))
        #expect(SubtitleFetchPolicy.isPublicHost("xn--bcher-kva.example.org"))
    }

    @Test func resolverRejectsNamesThatResolveToPrivateAddresses() async {
        let url = u("https://127.0.0.1.nip.io/a.vtt")
        #expect(SubtitleFetchPolicy.isFetchable(url))   // lexically fine
        for bad in ["127.0.0.1", "10.0.0.5", "::ffff:192.168.1.1", "fe80::1%en0"] {
            #expect(!(await SubtitleFetchPolicy.isFetchable(url, resolver: { _ in [bad] })))
        }
        // ANY private address rejects, none resolved rejects, resolver failure rejects.
        #expect(!(await SubtitleFetchPolicy.isFetchable(url, resolver: { _ in ["93.184.216.34", "10.0.0.5"] })))
        #expect(!(await SubtitleFetchPolicy.isFetchable(url, resolver: { _ in [] })))
        #expect(!(await SubtitleFetchPolicy.isFetchable(url, resolver: { _ in throw SubtitleFetchError.resolutionFailed })))
        #expect(await SubtitleFetchPolicy.isFetchable(url, resolver: { _ in ["93.184.216.34", "2606:4700::1111"] }))
    }

    @Test func junkAndMixedResolverResultsAreRejected() async {
        let url = u("https://mixed.example.net/a.vtt")
        #expect(!(await SubtitleFetchPolicy.isFetchable(url, resolver: { _ in ["evil.example.com"] })))
        #expect(!(await SubtitleFetchPolicy.isFetchable(url, resolver: { _ in ["8.8.8.8", "not-an-ip.example.com"] })))
        #expect(!(await SubtitleFetchPolicy.isFetchable(url, resolver: { _ in ["8.8.8.8", "192.168.1.5"] })))
        #expect(!(await SubtitleFetchPolicy.isFetchable(url, resolver: { _ in ["::ffff:127.0.0.1"] })))
        #expect(!(await SubtitleFetchPolicy.isFetchable(url, resolver: { _ in ["fe80::1%en0"] })))
        #expect(!(await SubtitleFetchPolicy.isFetchable(url, resolver: { _ in ["127.1"] })))   // non-strict form
        #expect(await SubtitleFetchPolicy.isFetchable(url, resolver: { _ in ["8.8.8.8", "2606:4700::1111%en0"] }))
    }

    @Test func neverReturningResolverTimesOut() async {
        let url = u("https://hang.example.net/a.vtt")
        let ok = await SubtitleFetchPolicy.isFetchable(url, resolver: { _ in
            await withCheckedContinuation { (_: CheckedContinuation<[String], Never>) in }
        }, timeout: 0.2)
        #expect(!ok)
    }

    @Test func invalidSubtitleOrTitleThroughWireLimit() {
        let good = subs(2)
        let invalid = ReceiverSubtitle(url: u("ftp://cdn.example.net/x.vtt"), language: "en", label: "x", format: "vtt")
        #expect(!ReceiverWireLimit.fits(.load(media, title: "t", subtitles: [invalid] + good)))
        let kept = ([invalid] + good).filter { $0.subtitleTrack != nil }
        #expect(kept == good)
        #expect(ReceiverWireLimit.fits(.load(media, title: "t", subtitles: kept)))
        #expect(!ReceiverWireLimit.fits(.load(media, title: String(repeating: "t", count: 2049), subtitles: [])))
        #expect(ReceiverWireLimit.fits(.load(media, title: String(repeating: "t", count: 2048), subtitles: [])))
    }

    @Test func redirectChecksHostSchemeAndHops() {
        let from = u("https://cdn.example.net/a.vtt")
        let ok = u("https://other.example.net/b.vtt")
        #expect(SubtitleFetchPolicy.isRedirectAllowed(from: from, to: ok, hops: 1))
        #expect(SubtitleFetchPolicy.isRedirectAllowed(from: from, to: ok, hops: 3))
        #expect(!SubtitleFetchPolicy.isRedirectAllowed(from: from, to: ok, hops: 4))
        #expect(!SubtitleFetchPolicy.isRedirectAllowed(from: from, to: u("https://192.168.0.2/b.vtt"), hops: 1))
        #expect(!SubtitleFetchPolicy.isRedirectAllowed(from: from, to: u("http://media.example.org/b.vtt"), hops: 1))
        // http -> https is acceptable on its own merits.
        #expect(SubtitleFetchPolicy.isRedirectAllowed(from: u("http://cdn.example.net/a.vtt"), to: ok, hops: 1))
    }

    @Test func byteCapAndStatus() {
        #expect(SubtitleFetchPolicy.canAccept(currentBytes: 0))
        #expect(SubtitleFetchPolicy.canAccept(currentBytes: 1_999_999))
        #expect(!SubtitleFetchPolicy.canAccept(currentBytes: 2_000_000))
        #expect(SubtitleFetchPolicy.canAccept(currentBytes: 1_000_000, adding: 1_000_000))
        #expect(!SubtitleFetchPolicy.canAccept(currentBytes: 1_000_000, adding: 1_000_001))
        #expect(SubtitleFetchPolicy.isAcceptableStatus(200))
        #expect(!SubtitleFetchPolicy.isAcceptableStatus(204))
        #expect(!SubtitleFetchPolicy.isAcceptableStatus(404))
        #expect(SubtitleFetchPolicy.requestTimeout == 10)
    }

    func subs(_ n: Int, pad: Int = 0) -> [ReceiverSubtitle] {
        (0..<n).map {
            ReceiverSubtitle(url: URL(string: "https://cdn.example.net/s\($0).vtt?sig=" + String(repeating: "a", count: pad))!,
                             language: "en", label: "Track \($0)", format: "vtt")
        }
    }

    @Test func trimsToSixteenBoundary() {
        #expect(SubtitleFetchPolicy.trimmed(subs(16)) { _ in true }.count == 16)
        let kept = SubtitleFetchPolicy.trimmed(subs(17)) { _ in true }
        #expect(kept.count == 16)
        #expect(kept.last?.label == "Track 15")
        #expect(SubtitleFetchPolicy.trimmed(subs(32)) { _ in true }.count == 16)
        #expect(ReceiverCommand.load(media, title: "t", subtitles: kept).isValid)
        #expect(!ReceiverCommand.load(media, title: "t", subtitles: subs(17)).isValid)
    }

    @Test func trimsToWireLimit() {
        let all = subs(16, pad: 6000)
        func command(_ s: [ReceiverSubtitle]) -> ReceiverCommand { .load(media, title: "t", subtitles: s) }
        let kept = SubtitleFetchPolicy.trimmed(all) { ReceiverWireLimit.fits(command($0)) }
        #expect(ReceiverWireLimit.fits(command(kept)))
        #expect(kept.count < all.count)
        // Adding the next track would not fit.
        #expect(!ReceiverWireLimit.fits(command(Array(all.prefix(kept.count + 1)))))
        #expect(Array(all.prefix(kept.count)) == kept)
        #expect(SubtitleFetchPolicy.trimmed(all) { $0.isEmpty }.isEmpty)
    }

    @Test func fullPacketWithWorstCaseMetadataStaysUnderLimit() throws {
        struct Meta: Codable { var sessionID: SessionID; var expectedRevision: SessionRevision?; var operationID: OperationID; var takeover: Bool }
        struct Packet: Codable { var command: ReceiverCommand; var sessionCommand: Meta }
        let longTitle = String(repeating: "t", count: 2048)
        let longURL = URL(string: "https://media.example.org/" + String(repeating: "m", count: 8000))!
        func command(_ s: [ReceiverSubtitle]) -> ReceiverCommand { .load(longURL, title: longTitle, subtitles: s) }
        let kept = SubtitleFetchPolicy.trimmed(subs(16, pad: 3000)) { ReceiverWireLimit.fits(command($0)) }
        let meta = Meta(sessionID: SessionID(), expectedRevision: SessionRevision(UInt64.max), operationID: OperationID(), takeover: true)
        let body = try JSONEncoder().encode(Packet(command: command(kept), sessionCommand: meta))
        #expect(body.count <= ReceiverWireLimit.maximum)
        #expect(ReceiverWireLimit.maximum == 16_384)
    }

    @Test func nothingDroppedWhenSmall() {
        #expect(SubtitleFetchPolicy.trimmed(subs(3)) { _ in true }.count == 3)
        #expect(SubtitleFetchPolicy.trimmed([]) { _ in true }.isEmpty)
    }

    @Test func trimmedBinarySearchMatchesAllThresholdsInLogarithmicCalls() {
        let all = subs(16)
        for maxAllowed in 0...16 {
            var calls = 0
            let kept = SubtitleFetchPolicy.trimmed(all) { candidate in
                calls += 1
                return candidate.count <= maxAllowed
            }
            #expect(kept == Array(all.prefix(maxAllowed)))
            // Full-list fast path takes 1 call; otherwise binary search over 0...15 takes at most 5 calls.
            #expect(calls <= 6)
        }
        #expect(SubtitleFetchPolicy.trimmed(all, maxCount: 0) { _ in true }.isEmpty)
        #expect(SubtitleFetchPolicy.trimmed(all, maxCount: -1) { _ in true }.isEmpty)
    }

    @Test func mixedCaseSchemesAndReservedDotSuffixesEnforcePolicy() {
        #expect(SubtitleFetchPolicy.isFetchable(u("HTTPS://cdn.example.net/sub.vtt")))
        #expect(!SubtitleFetchPolicy.isFetchable(u("HTTP://cdn.example.net/sub.vtt")))
        #expect(!SubtitleFetchPolicy.isFetchable(u("https://sub.home.arpa/sub.vtt")))
        #expect(!SubtitleFetchPolicy.isFetchable(u("https://fritz.box/sub.vtt")))
        #expect(!SubtitleFetchPolicy.isFetchable(u("https://printer.local/sub.vtt")))
        #expect(SubtitleFetchPolicy.isFetchable(u("https://notlocal.example.net/sub.vtt")))
        #expect(SubtitleFetchPolicy.isPublicHost("2606:4700:4700::1111"))
        #expect(!SubtitleFetchPolicy.isPublicHost("fe80::1%en0"))
        #expect(!SubtitleFetchPolicy.isPublicHost("2001:db8::1"))
        #expect(!SubtitleFetchPolicy.isPublicHost("::ffff:127.0.0.1"))
        #expect(SubtitleFetchPolicy.isPublicHost("::ffff:1.1.1.1"))
    }

    @Test func numericLookupDecodesCleanUTF8WithoutTrailingNulls() throws {
        let addresses = try SubtitleFetcher.lookup("127.0.0.1")
        #expect(addresses == ["127.0.0.1"])
        #expect(addresses.allSatisfy { !$0.contains("\u{0}") })
    }
}
