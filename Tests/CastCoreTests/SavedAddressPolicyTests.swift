import Foundation
import Testing
@testable import CastCore

private func saved(_ raw: String) throws -> String? {
    SavedAddressPolicy.sanitize(try #require(URL(string: raw)))?.absoluteString
}

@Test func unknownHostsStripEveryQueryKeyAndFragment() throws {
    #expect(try saved("https://example.com/video?token=secret#fragment") == "https://example.com/video")
    #expect(try saved("https://example.com/watch?v=A&list=B") == "https://example.com/watch")
    #expect(try saved("https://user:secret@example.com/video") == nil)
}

@Test func youTubeVideosStayDistinct() throws {
    #expect(try saved("https://www.youtube.com/watch?v=AAAAAAAAAAA") == "https://www.youtube.com/watch?v=AAAAAAAAAAA")
    #expect(try saved("https://www.youtube.com/watch?v=BBBBBBBBBBB") == "https://www.youtube.com/watch?v=BBBBBBBBBBB")
    #expect(try saved("https://m.youtube.com/watch?v=abc_DEF-123") == "https://m.youtube.com/watch?v=abc_DEF-123")
    #expect(try saved("https://music.youtube.com/watch?v=abcdefghijk") == "https://music.youtube.com/watch?v=abcdefghijk")
    #expect(try saved("https://youtu.be/abc?list=PL1&si=x") == "https://youtu.be/abc?list=PL1")
}

@Test func nonAllowlistedKeysAndFragmentAreStrippedAndOrderIsStable() throws {
    #expect(try saved("https://www.youtube.com/watch?si=tok&v=abcdefghijk&t=10&token=secret&list=PL1#x") == "https://www.youtube.com/watch?list=PL1&v=abcdefghijk")
    #expect(try saved("https://www.youtube.com/watch?list=PL1&v=abcdefghijk") == "https://www.youtube.com/watch?list=PL1&v=abcdefghijk")
    #expect(try saved("https://www.youtube.com/watch?V=abcdefghijk") == "https://www.youtube.com/watch")
}

@Test func lookalikeHostsAreNotAllowlisted() throws {
    #expect(try saved("https://evilyoutube.com/watch?v=abcdefghijk") == "https://evilyoutube.com/watch")
    #expect(try saved("https://youtube.com.evil.example/watch?v=abcdefghijk") == "https://youtube.com.evil.example/watch")
    #expect(try saved("https://notyoutu.be/x?list=PL1") == "https://notyoutu.be/x")
}

@Test func maliciousOrNonTokenValuesAreDropped() throws {
    let bad = [
        "v=a%26token%3Dsecret", "v=https%3A%2F%2Fx.example%2F%3Ftoken%3D1", "v=", "v=abc.def", "v=a%20b",
        "v=" + String(repeating: "A", count: 12), "list=" + String(repeating: "A", count: 49), "v=%C3%A9"
    ]
    for query in bad {
        #expect(try saved("https://www.youtube.com/watch?\(query)") == "https://www.youtube.com/watch", "\(query)")
    }
}

@Test func firstOccurrenceOfAKeyWinsEvenWhenMalformed() throws {
    #expect(try saved("https://www.youtube.com/watch?v=AAAAAAAAAAA&v=BBBBBBBBBBB") == "https://www.youtube.com/watch?v=AAAAAAAAAAA")
    #expect(try saved("https://www.youtube.com/watch?v=bad.&v=BBBBBBBBBBB") == "https://www.youtube.com/watch")
}

@Test func hostIsNormalizedBeforeMatching() throws {
    #expect(try saved("https://www.youtube.com./watch?v=AAAAAAAAAAA") == "https://www.youtube.com./watch?v=AAAAAAAAAAA")
    #expect(try saved("https://YOUTUBE.COM/watch?v=AAAAAAAAAAA") == "https://YOUTUBE.COM/watch?v=AAAAAAAAAAA")
    #expect(try saved("https://youtube.com/watch?v=AAAAAAAAAAA") == "https://youtube.com/watch?v=AAAAAAAAAAA")
    #expect(try saved("https://evilyoutube.com./watch?v=AAAAAAAAAAA") == "https://evilyoutube.com./watch")
}

@Test func keysAreScopedToPathsAndLengths() throws {
    let token48 = String(repeating: "A", count: 48)
    #expect(try saved("https://www.youtube.com/results?v=AAAAAAAAAAAAAAAA&list=\(token48)") == "https://www.youtube.com/results")
    #expect(try saved("https://accounts.youtube.com/oauth?v=AAAAAAAAAAA&list=PL1") == "https://accounts.youtube.com/oauth")
    #expect(try saved("https://studio.youtube.com/watch/?v=AAAAAAAAAAA") == "https://studio.youtube.com/watch/")
    #expect(try saved("https://www.youtube.com/playlist?list=\(token48)&v=AAAAAAAAAAA") == "https://www.youtube.com/playlist?list=\(token48)")
    #expect(try saved("https://www.youtube.com/watch?v=AAAAAAAAAAA&list=\(token48)") == "https://www.youtube.com/watch?list=\(token48)&v=AAAAAAAAAAA")
    #expect(try saved("https://www.youtube.com/watch?list=\(token48)A") == "https://www.youtube.com/watch")
    #expect(try saved("https://www.youtube.com/watch?v=AAAAAAAAAA") == "https://www.youtube.com/watch")
    #expect(try saved("https://www.youtube.com/watch?v=AAAAAAAAAAAA") == "https://www.youtube.com/watch")
    #expect(try saved("https://youtu.be/AAAAAAAAAAA?v=BBBBBBBBBBB&list=PL1") == "https://youtu.be/AAAAAAAAAAA?list=PL1")
}

@Test func sanitizingIsIdempotentAndAcceptsLegacyStrippedAddresses() throws {
    let once = try #require(try saved("https://www.youtube.com/watch?v=abcdefghijk&si=x"))
    #expect(try saved(once) == once)
    #expect(try saved("https://www.youtube.com/watch") == "https://www.youtube.com/watch")
    #expect(try saved("https://example.com/clean/path") == "https://example.com/clean/path")
    #expect(try saved("https://example.com/clean/path#section") == "https://example.com/clean/path")
    #expect(try saved("https://example.com/clean/path?") == "https://example.com/clean/path")
}
