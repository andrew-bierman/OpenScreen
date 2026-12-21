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
    #expect(try saved("https://music.youtube.com/watch?v=abc") == "https://music.youtube.com/watch?v=abc")
    #expect(try saved("https://youtu.be/abc?list=PL1&si=x") == "https://youtu.be/abc?list=PL1")
}

@Test func nonAllowlistedKeysAndFragmentAreStrippedAndOrderIsStable() throws {
    #expect(try saved("https://www.youtube.com/watch?si=tok&v=abc&t=10&token=secret&list=PL1#x") == "https://www.youtube.com/watch?list=PL1&v=abc")
    #expect(try saved("https://www.youtube.com/watch?list=PL1&v=abc") == "https://www.youtube.com/watch?list=PL1&v=abc")
    #expect(try saved("https://www.youtube.com/watch?V=abc") == "https://www.youtube.com/watch")
}

@Test func lookalikeHostsAreNotAllowlisted() throws {
    #expect(try saved("https://evilyoutube.com/watch?v=abc") == "https://evilyoutube.com/watch")
    #expect(try saved("https://youtube.com.evil.example/watch?v=abc") == "https://youtube.com.evil.example/watch")
    #expect(try saved("https://notyoutu.be/x?list=PL1") == "https://notyoutu.be/x")
}

@Test func maliciousOrNonTokenValuesAreDropped() throws {
    let bad = [
        "v=a%26token%3Dsecret", "v=https%3A%2F%2Fx.example%2F%3Ftoken%3D1", "v=", "v=abc.def", "v=a%20b",
        "v=" + String(repeating: "A", count: 17), "list=" + String(repeating: "A", count: 49), "v=%C3%A9"
    ]
    for query in bad {
        #expect(try saved("https://www.youtube.com/watch?\(query)") == "https://www.youtube.com/watch", "\(query)")
    }
}

@Test func duplicateKeysKeepFirstOnly() throws {
    #expect(try saved("https://www.youtube.com/watch?v=A&v=B") == "https://www.youtube.com/watch?v=A")
    #expect(try saved("https://www.youtube.com/watch?v=bad.&v=B") == "https://www.youtube.com/watch?v=B")
}

@Test func sanitizingIsIdempotentAndAcceptsLegacyStrippedAddresses() throws {
    let once = try #require(try saved("https://www.youtube.com/watch?v=abc&si=x"))
    #expect(try saved(once) == once)
    #expect(try saved("https://www.youtube.com/watch") == "https://www.youtube.com/watch")
}
