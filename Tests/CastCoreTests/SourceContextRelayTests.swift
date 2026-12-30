import Foundation
import Testing
@testable import CastCore

@Suite("SourceContextPolicy, HLSPlaylistRewriter, and RelayTokenSigner")
struct SourceContextRelayTests {
    // MARK: - PureSHA256 & HMAC-SHA256 RFC Vectors

    @Test("PureSHA256 matches NIST SHA-256 and RFC 4231 HMAC-SHA256 test vectors")
    func sha256AndHmacRFCVectors() {
        // NIST FIPS 180-4 SHA-256 vectors:
        #expect(PureSHA256.hexDigest("") == "e3b0c44298fc1c149afbf4c8996fb92427ae41e4649b934ca495991b7852b855")
        #expect(PureSHA256.hexDigest("abc") == "ba7816bf8f01cfea414140de5dae2223b00361a396177a9cb410ff61f20015ad")

        // RFC 4231 Test Case 1: key = 20 bytes of 0x0b, data = "Hi There"
        let key1 = [UInt8](repeating: 0x0b, count: 20)
        let data1 = [UInt8]("Hi There".utf8)
        #expect(
            PureSHA256.hexString(PureSHA256.hmac(key: key1, message: data1))
                == "b0344c61d8db38535ca8afceaf0bf12b881dc200c9833da726e9376c2e32cff7"
        )

        // RFC 4231 Test Case 2: key = "Jefe", data = "what do ya want for nothing?"
        let key2 = [UInt8]("Jefe".utf8)
        let data2 = [UInt8]("what do ya want for nothing?".utf8)
        #expect(
            PureSHA256.hexString(PureSHA256.hmac(key: key2, message: data2))
                == "5bdcc146bf60754e6a042426089575c75a003f089d2739839dec58b964ec3843"
        )

        // RFC 4231 Test Case 3: key = 20 bytes of 0xaa, data = 50 bytes of 0xdd
        let key3 = [UInt8](repeating: 0xaa, count: 20)
        let data3 = [UInt8](repeating: 0xdd, count: 50)
        #expect(
            PureSHA256.hexString(PureSHA256.hmac(key: key3, message: data3))
                == "773ea91e36800e46854db8ebd09181a72959098b3ef8c122d9635514ced565fe"
        )
    }

    // MARK: - RelayTokenSigner

    @Test("RelayTokenSigner binds session, targetURL, privacy scope, expiry, and revokes on key rotation")
    func relayTokenSigningAndRevocation() throws {
        let now = Date(timeIntervalSince1970: 1_800_000_000)
        var signer = try RelayTokenSigner(
            key: Data(repeating: 0x42, count: 32),
            keyID: "k-initial",
            clockSkew: 5
        )
        #expect(!signer.description.contains("42"))

        let mediaURL = URL(string: "https://cdn.example.org/stream/seg001.ts?sig=secret")!
        let otherURL = URL(string: "https://cdn.example.org/stream/seg002.ts")!

        let token = try signer.mint(
            sessionID: "sess-1",
            targetURL: mediaURL,
            ttl: 120,
            isPrivate: true,
            now: now
        )

        let claims = try signer.verify(
            token: token,
            expectedSessionID: "sess-1",
            expectedTargetURL: mediaURL,
            expectedPrivate: true,
            now: now.addingTimeInterval(60)
        )
        #expect(claims.sessionID == "sess-1")
        #expect(claims.isPrivate)
        #expect(!claims.description.contains("secret"))

        // Wrong session rejected.
        #expect(throws: RelayTokenError.sessionMismatch) {
            _ = try signer.verify(token: token, expectedSessionID: "sess-2", expectedTargetURL: mediaURL, expectedPrivate: true, now: now)
        }
        // Wrong target URL rejected.
        #expect(throws: RelayTokenError.targetURLMismatch) {
            _ = try signer.verify(token: token, expectedSessionID: "sess-1", expectedTargetURL: otherURL, expectedPrivate: true, now: now)
        }
        // Privacy scope mismatch rejected.
        #expect(throws: RelayTokenError.privacyScopeMismatch) {
            _ = try signer.verify(token: token, expectedSessionID: "sess-1", expectedTargetURL: mediaURL, expectedPrivate: false, now: now)
        }
        // Expired beyond clock skew rejected.
        #expect(throws: RelayTokenError.expired) {
            _ = try signer.verify(token: token, expectedSessionID: "sess-1", expectedTargetURL: mediaURL, expectedPrivate: true, now: now.addingTimeInterval(130))
        }
        // Tampered signature rejected.
        let forged = token.dropLast() + (token.last == "A" ? "B" : "A")
        #expect(throws: RelayTokenError.signatureMismatch) {
            _ = try signer.verify(token: String(forged), expectedSessionID: "sess-1", expectedTargetURL: mediaURL, expectedPrivate: true, now: now)
        }

        // Instant revocation via session key rotation.
        try signer.rotateKey(newKey: Data(repeating: 0x99, count: 32), newKeyID: "k-rotated")
        #expect(throws: RelayTokenError.unknownKeyID) {
            _ = try signer.verify(token: token, expectedSessionID: "sess-1", expectedTargetURL: mediaURL, expectedPrivate: true, now: now)
        }
    }

    // MARK: - SourceContextPolicy

    @Test("SourceContextPolicy strips cross-origin credentials, isolates private sessions, and redacts logs")
    func sourceContextHeaderSanitizationAndRedirects() throws {
        let origin = URL(string: "https://media.example.org/watch/123")!
        let sameOriginMedia = URL(string: "https://media.example.org/hls/master.m3u8?token=abc")!
        let crossOriginCDN = URL(string: "https://cdn.otherdomain.net/hls/seg1.ts")!

        let policy = SourceContextPolicy(allowSameOriginAuth: true)
        let sanitized = try policy.sanitize(
            rawHeaders: [
                "Referer": "https://media.example.org/watch/123?secret=1",
                "User-Agent": "OpenScreen/1.0",
                "Range": "bytes=0-1023",
                "Cookie": "sid=super-secret-cookie",
                "Authorization": "Bearer top-secret-token",
                "X-Internal-Debug": "should-be-dropped"
            ],
            for: sameOriginMedia,
            pageOriginURL: origin,
            sessionIsPrivate: true,
            sourceIsPrivate: true
        )

        #expect(sanitized.headers["Cookie"] == "sid=super-secret-cookie")
        #expect(sanitized.headers["Authorization"] == "Bearer top-secret-token")
        #expect(sanitized.headers["X-Internal-Debug"] == nil)
        #expect(!sanitized.description.contains("super-secret-cookie"))
        #expect(!sanitized.description.contains("top-secret-token"))
        #expect(!sanitized.description.contains("token=abc"))

        // Cross-origin redirect strips Cookie and Authorization and strips Referer query.
        let redirected = try policy.headersForRedirect(existing: sanitized, to: crossOriginCDN, hop: 1)
        #expect(redirected.headers["Cookie"] == nil)
        #expect(redirected.headers["Authorization"] == nil)
        #expect(redirected.headers["Referer"] == "https://media.example.org/watch/123")
        #expect(redirected.headers["Range"] == "bytes=0-1023")

        // Exceeding redirect cap throws.
        #expect(throws: SourceContextError.redirectLimitExceeded) {
            _ = try policy.headersForRedirect(existing: sanitized, to: crossOriginCDN, hop: 4)
        }

        // Private-tab header cannot leak into non-private session.
        #expect(throws: SourceContextError.privateSessionMismatch) {
            _ = try policy.sanitize(
                rawHeaders: ["Cookie": "sid=1"],
                for: sameOriginMedia,
                pageOriginURL: origin,
                sessionIsPrivate: false,
                sourceIsPrivate: true
            )
        }

        // CRLF header injection rejected.
        #expect(throws: SourceContextError.invalidHeaderValue) {
            _ = try policy.sanitize(
                rawHeaders: ["User-Agent": "Bad\r\nX-Injected: yes"],
                for: sameOriginMedia
            )
        }
    }

    // MARK: - HLSPlaylistRewriter

    @Test("HLSPlaylistRewriter rewrites master/media URIs and rejects file/javascript schemes in EXT-X-KEY")
    func hlsPlaylistRewriteAndInjectionBlocking() throws {
        let now = Date(timeIntervalSince1970: 1_800_000_000)
        let signer = try RelayTokenSigner(key: Data(repeating: 0x33, count: 32), keyID: "k-hls")
        let rewriter = HLSPlaylistRewriter()
        let upstream = URL(string: "https://cdn.example.org/live/master.m3u8")!
        let relayBase = URL(string: "http://127.0.0.1:49152")!

        let mediaPlaylist = """
        #EXTM3U
        #EXT-X-VERSION:7
        #EXT-X-TARGETDURATION:6
        #EXT-X-KEY:METHOD=AES-128,URI="keys/enc.key",IV=0x1234
        #EXT-X-MAP:URI="init.mp4"
        #EXTINF:6.0,
        segments/seg001.m4s
        #EXT-X-ENDLIST
        """

        let rewritten = try rewriter.rewrite(
            playlist: mediaPlaylist,
            upstreamBaseURL: upstream,
            relayBaseURL: relayBase,
            signer: signer,
            sessionID: "sess-hls",
            ttl: 300,
            isPrivate: false,
            now: now
        )

        #expect(rewritten.contains("#EXT-X-KEY:METHOD=AES-128,URI=\"http://127.0.0.1:49152/relay?"))
        #expect(rewritten.contains("#EXT-X-MAP:URI=\"http://127.0.0.1:49152/relay?"))
        #expect(rewritten.contains("\nhttp://127.0.0.1:49152/relay?"))

        // Extract the rewritten segment URL and verify its signed token against the resolved upstream URL.
        let segmentLine = try #require(rewritten.split(separator: "\n").first { $0.hasPrefix("http://127.0.0.1:49152/relay?") })
        let comps = try #require(URLComponents(string: String(segmentLine)))
        let uParam = try #require(comps.queryItems?.first(where: { $0.name == "u" })?.value)
        let tParam = try #require(comps.queryItems?.first(where: { $0.name == "t" })?.value)
        #expect(uParam == "https://cdn.example.org/live/segments/seg001.m4s")
        let claims = try signer.verify(
            token: tParam,
            expectedSessionID: "sess-hls",
            expectedTargetURL: URL(string: uParam)!,
            expectedPrivate: false,
            now: now
        )
        #expect(claims.sessionID == "sess-hls")

        // SSRF / file-scheme injection inside #EXT-X-KEY is strictly rejected.
        let hostileKeyPlaylist = """
        #EXTM3U
        #EXT-X-KEY:METHOD=AES-128,URI="file:///etc/passwd"
        #EXTINF:6.0,
        seg001.ts
        """
        #expect(throws: HLSRewriteError.unsafeURI("file:<redacted>")) {
            _ = try rewriter.rewrite(
                playlist: hostileKeyPlaylist,
                upstreamBaseURL: upstream,
                relayBaseURL: relayBase,
                signer: signer,
                sessionID: "sess-hls",
                now: now
            )
        }
    }
}
