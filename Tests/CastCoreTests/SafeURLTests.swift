import Foundation
import Testing
@testable import CastCore

@Suite("SafeURL")
struct SafeURLTests {
    @Test func displayRedactsCredentialsPathQueryFragmentAndPort() {
        let full = URL(string: "https://alice:s3cr3t@media.example.org:8443/hls/master.m3u8?token=xyz&exp=999#t=10")!
        #expect(SafeURL.display(full) == "https://media.example.org")

        let http = URL(string: "http://example.com/video.mp4")!
        #expect(SafeURL.display(http) == "http://example.com")
    }

    @Test func displayHandlesIPv6AndMissingHostOrScheme() {
        let ipv6 = URL(string: "http://[2001:db8::1]:8080/live.m3u8?auth=1")!
        #expect(SafeURL.display(ipv6) == "http://2001:db8::1")

        let noHost = URL(string: "about:blank")!
        #expect(SafeURL.display(noHost) == "Hidden address")

        let relative = URL(string: "streams/720.m3u8")!
        #expect(SafeURL.display(relative) == "Hidden address")
    }

    @Test func isNetworkMediaAcceptsHTTPAndHTTPSIncludingUppercase() {
        #expect(SafeURL.isNetworkMedia(URL(string: "https://example.org/a.m3u8")!))
        #expect(SafeURL.isNetworkMedia(URL(string: "http://example.org/a.mp4")!))
        #expect(SafeURL.isNetworkMedia(URL(string: "HTTPS://example.org/a.m3u8")!))
        #expect(SafeURL.isNetworkMedia(URL(string: "HTTP://example.org:8080/a.mp4?k=v")!))
    }

    @Test func isNetworkMediaAcceptsIPv6WithAndWithoutPort() {
        #expect(SafeURL.isNetworkMedia(URL(string: "http://[::1]:8080/stream.m3u8")!))
        #expect(SafeURL.isNetworkMedia(URL(string: "https://[2001:db8::1]/stream.m3u8")!))
    }

    @Test func isNetworkMediaRejectsNonHTTPSSchemesAndMissingHost() {
        let rejected = [
            "file:///Users/test/video.mp4",
            "ftp://example.org/video.mp4",
            "rtsp://example.org/live",
            "blob:https://example.org/1234",
            "data:video/mp4;base64,AAAA",
            "javascript:alert(1)",
            "custom://app/play",
            "https:///missing-host.mp4"
        ]
        for raw in rejected {
            let url = URL(string: raw)!
            #expect(!SafeURL.isNetworkMedia(url), "Expected rejection for \(raw)")
        }
    }

    @Test func isNetworkMediaRejectsCredentials() {
        #expect(!SafeURL.isNetworkMedia(URL(string: "https://user@example.org/a.mp4")!))
        #expect(!SafeURL.isNetworkMedia(URL(string: "https://:password@example.org/a.mp4")!))
        #expect(!SafeURL.isNetworkMedia(URL(string: "https://user:password@example.org/a.mp4")!))
    }

    @Test func isNetworkMediaEnforces8192ByteLimit() {
        let prefix = "https://example.org/"
        let exactSuffix = String(repeating: "a", count: 8192 - prefix.utf8.count)
        let exactURL = URL(string: prefix + exactSuffix)!
        #expect(exactURL.absoluteString.utf8.count == 8192)
        #expect(SafeURL.isNetworkMedia(exactURL))

        let tooLongURL = URL(string: prefix + exactSuffix + "b")!
        #expect(tooLongURL.absoluteString.utf8.count == 8193)
        #expect(!SafeURL.isNetworkMedia(tooLongURL))
    }

    @Test func isNetworkMediaHandlesMixedCaseSchemesAndRejectsNearMatches() {
        #expect(SafeURL.isNetworkMedia(URL(string: "HtTpS://example.org/stream.m3u8")!))
        #expect(SafeURL.isNetworkMedia(URL(string: "hTtP://example.org/video.mp4")!))
        #expect(!SafeURL.isNetworkMedia(URL(string: "httpsx://example.org/stream.m3u8")!))
        #expect(!SafeURL.isNetworkMedia(URL(string: "htt://example.org/stream.m3u8")!))
        #expect(!SafeURL.isNetworkMedia(URL(string: "httpp://example.org/stream.m3u8")!))
    }
}
