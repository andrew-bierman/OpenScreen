import Foundation
import Testing
@testable import CastCore

@Suite("SubtitleFetchPolicy")
struct SubtitleFetchPolicyTests {
    let media = URL(string: "http://media.example.org/video.m3u8")!
    func u(_ s: String) -> URL { URL(string: s)! }

    @Test func allowsHTTPSPublicHosts() {
        #expect(SubtitleFetchPolicy.isFetchable(u("https://cdn.example.net/a.vtt?sig=1"), mediaURL: media))
        #expect(SubtitleFetchPolicy.isFetchable(u("https://93.184.216.34/a.vtt"), mediaURL: media))
        #expect(SubtitleFetchPolicy.isFetchable(u("https://[2606:4700::1111]/a.vtt"), mediaURL: media))
    }

    @Test func httpOnlyForMediaHost() {
        #expect(SubtitleFetchPolicy.isFetchable(u("http://media.example.org/a.vtt"), mediaURL: media))
        #expect(SubtitleFetchPolicy.isFetchable(u("http://MEDIA.example.org./a.vtt"), mediaURL: media))
        #expect(!SubtitleFetchPolicy.isFetchable(u("http://other.example.org/a.vtt"), mediaURL: media))
    }

    @Test(arguments: [
        "https://localhost/a.vtt", "https://127.0.0.1/a.vtt", "https://127.1/a.vtt", "https://2130706433/a.vtt",
        "https://0x7f.0.0.1/a.vtt", "https://0.0.0.0/a.vtt", "https://10.0.0.5/a.vtt", "https://172.16.0.1/a.vtt",
        "https://172.31.255.255/a.vtt", "https://192.168.1.1/a.vtt", "https://169.254.169.254/a.vtt",
        "https://100.64.0.1/a.vtt", "https://224.0.0.1/a.vtt", "https://tv.local/a.vtt", "https://tv.local./a.vtt",
        "https://nas/a.vtt", "https://x.localhost/a.vtt",
        "https://[::1]/a.vtt", "https://[::]/a.vtt", "https://[fe80::1]/a.vtt", "https://[fc00::1]/a.vtt",
        "https://[fd12:3456::1]/a.vtt", "https://[ff02::1]/a.vtt",
        "https://[::ffff:127.0.0.1]/a.vtt", "https://[::ffff:10.1.2.3]/a.vtt", "https://[::ffff:c0a8:0101]/a.vtt",
        "https://[64:ff9b::7f00:1]/a.vtt", "https://[2002:7f00:1::]/a.vtt",
    ])
    func rejectsInternalHosts(_ raw: String) {
        let url = u(raw)
        #expect(!SubtitleFetchPolicy.isFetchable(url, mediaURL: media))
        // Even when the media itself is on that host.
        #expect(!SubtitleFetchPolicy.isFetchable(url, mediaURL: url))
    }

    @Test func mappedPublicIPv6IsAllowed() {
        #expect(SubtitleFetchPolicy.isFetchable(u("https://[::ffff:93.184.216.34]/a.vtt"), mediaURL: media))
    }

    @Test func rejectsOtherSchemesAndCredentials() {
        #expect(!SubtitleFetchPolicy.isFetchable(u("ftp://cdn.example.net/a.vtt"), mediaURL: media))
        #expect(!SubtitleFetchPolicy.isFetchable(u("https://user:pw@cdn.example.net/a.vtt"), mediaURL: media))
    }

    @Test func redirectChecksHostSchemeAndHops() {
        let from = u("https://cdn.example.net/a.vtt")
        #expect(SubtitleFetchPolicy.isRedirectAllowed(from: from, to: u("https://other.example.net/b.vtt"), mediaURL: media, hops: 1))
        #expect(!SubtitleFetchPolicy.isRedirectAllowed(from: from, to: u("https://192.168.0.2/b.vtt"), mediaURL: media, hops: 1))
        #expect(!SubtitleFetchPolicy.isRedirectAllowed(from: from, to: u("http://media.example.org/b.vtt"), mediaURL: media, hops: 1))
        #expect(!SubtitleFetchPolicy.isRedirectAllowed(from: from, to: u("https://other.example.net/b.vtt"), mediaURL: media, hops: 4))
        let httpFrom = u("http://media.example.org/a.vtt")
        #expect(SubtitleFetchPolicy.isRedirectAllowed(from: httpFrom, to: u("http://media.example.org/b.vtt"), mediaURL: media, hops: 1))
        #expect(!SubtitleFetchPolicy.isRedirectAllowed(from: httpFrom, to: u("http://evil.example.org/b.vtt"), mediaURL: media, hops: 1))
    }

    @Test func byteCapAndStatus() {
        #expect(SubtitleFetchPolicy.canAccept(currentBytes: 0))
        #expect(SubtitleFetchPolicy.canAccept(currentBytes: 1_999_999))
        #expect(!SubtitleFetchPolicy.canAccept(currentBytes: 2_000_000))
        #expect(!SubtitleFetchPolicy.canAccept(currentBytes: 1_999_999, adding: 2))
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

    @Test func trimsToSixteen() {
        let kept = SubtitleFetchPolicy.trimmed(subs(32)) { _ in true }
        #expect(kept.count == 16)
        #expect(kept.first?.label == "Track 0")
        #expect(kept.last?.label == "Track 15")
        let command = ReceiverCommand.load(media, title: "t", subtitles: kept)
        #expect(command.isValid)
    }

    @Test func trimsToWireLimit() {
        let all = subs(16, pad: 6000)
        let limit = 16_384 - 1_024
        let kept = SubtitleFetchPolicy.trimmed(all) { candidate in
            let cmd = ReceiverCommand.load(media, title: "t", subtitles: candidate)
            return ((try? JSONEncoder().encode(cmd))?.count ?? .max) <= limit
        }
        #expect(kept.count == 2)
        #expect(Array(all.prefix(2)) == kept)
        #expect(ReceiverCommand.load(media, title: "t", subtitles: kept).isValid)
        #expect(SubtitleFetchPolicy.trimmed(all) { $0.isEmpty }.isEmpty)
    }

    @Test func nothingDroppedWhenSmall() {
        #expect(SubtitleFetchPolicy.trimmed(subs(3)) { _ in true }.count == 3)
        #expect(SubtitleFetchPolicy.trimmed([]) { _ in true }.isEmpty)
    }
}
