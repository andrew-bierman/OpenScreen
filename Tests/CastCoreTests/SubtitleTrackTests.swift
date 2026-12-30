import Foundation
import Testing
@testable import CastCore

@Test func subtitleTrackValidationAndRedaction() throws {
    let vttURL = URL(string: "https://cdn.example.org/subs/en.vtt?token=secret")!
    let track = try SubtitleTrack(url: vttURL, language: " EN-us ", label: "  English (CC)  ")
    #expect(track.format == .vtt)
    #expect(track.language == "en-US")
    #expect(track.label == "English (CC)")
    #expect(track.id == vttURL.absoluteString)
    #expect(track.safeDescription == "https://cdn.example.org")
    #expect(!track.safeDescription.contains("secret"))

    let srtTrack = try SubtitleTrack(
        url: URL(string: "https://cdn.example.org/subs/zh.srt")!,
        language: "zh-hant-tw",
        label: "繁體中文"
    )
    #expect(srtTrack.format == .srt)
    #expect(srtTrack.language == "zh-Hant-TW")

    let explicitTrack = try SubtitleTrack(
        url: URL(string: "https://cdn.example.org/subs/caption?id=42")!,
        language: "es-419",
        label: "Español",
        format: .vtt
    )
    #expect(explicitTrack.format == .vtt)
    #expect(explicitTrack.language == "es-419")

    let upperExtTrack = try SubtitleTrack(
        url: URL(string: "https://cdn.example.org/subs/FIL.VTT")!,
        language: "fil",
        label: "Filipino"
    )
    #expect(upperExtTrack.format == .vtt)
    #expect(upperExtTrack.language == "fil")

    #expect(try SubtitleTrack.sanitizeLanguageTag("yue") == "yue")
    #expect(try SubtitleTrack.sanitizeLanguageTag("de-de-u-CO-phonebk") == "de-DE-u-co-phonebk")
    #expect(try SubtitleTrack.sanitizeLanguageTag("en-us-x-TW") == "en-US-x-tw")
}

@Test func subtitleTrackRejectsUnsafeURLsAndMetadata() throws {
    let validURL = URL(string: "https://example.org/sub.vtt")!

    for unsafeURL in [
        "file:///tmp/sub.vtt",
        "blob:https://example.org/sub.vtt",
        "data:text/vtt,WEBVTT",
        "javascript:alert(1)",
        "https://user:pass@example.org/sub.vtt"
    ] {
        #expect(throws: SubtitleValidationError.unsupportedURL) {
            try SubtitleTrack(url: URL(string: unsafeURL)!, language: "en", label: "English")
        }
    }
    #expect(throws: SubtitleValidationError.unsupportedFormat) {
        try SubtitleTrack(url: URL(string: "https://example.org/sub.txt")!, language: "en", label: "English")
    }

    for badLang in ["", "   ", "e", "english", "en_US", "en--US", "-en", "en-", "en US", "en/us", "éñ", String(repeating: "a", count: 65)] {
        #expect(throws: SubtitleValidationError.invalidLanguageTag) {
            try SubtitleTrack(url: validURL, language: badLang, label: "English")
        }
    }

    #expect(throws: SubtitleValidationError.invalidLabel) {
        try SubtitleTrack(url: validURL, language: "en", label: "   ")
    }
    #expect(throws: SubtitleValidationError.invalidLabel) {
        try SubtitleTrack(url: validURL, language: "en", label: "Line1\nLine2")
    }
    #expect(throws: SubtitleValidationError.invalidLabel) {
        try SubtitleTrack(url: validURL, language: "en", label: "Bad\u{0000}Label")
    }
    #expect(throws: SubtitleValidationError.invalidLabel) {
        try SubtitleTrack(url: validURL, language: "en", label: String(repeating: "a", count: SubtitleTrack.maxLabelBytes + 1))
    }
    // 43 * 3 UTF-8 bytes = 129 bytes > 128 byte cap
    #expect(throws: SubtitleValidationError.invalidLabel) {
        try SubtitleTrack(url: validURL, language: "en", label: String(repeating: "あ", count: 43))
    }
}

@Test func srtToWebVTTDeterministicNormalizationAndConversion() throws {
    let lfSRT = """
    1
    00:00:01,000 --> 00:00:03,500
    Hello world!

    2
    00:00:04,250 --> 00:00:06,000
    Line one
    Line two
    """

    let bomCrlfSRT = "\u{FEFF}" + lfSRT.replacingOccurrences(of: "\n", with: "\r\n") + "\r\n\r\n"
    let standaloneCRSRT = lfSRT.replacingOccurrences(of: "\n", with: "\r")

    let expected = """
    WEBVTT

    00:00:01.000 --> 00:00:03.500
    Hello world!

    00:00:04.250 --> 00:00:06.000
    Line one
    Line two

    """

    let fromLF = try SubtitleConverter.srtToWebVTT(lfSRT)
    let fromBOMCRLF = try SubtitleConverter.srtToWebVTT(bomCrlfSRT)
    let fromCR = try SubtitleConverter.srtToWebVTT(standaloneCRSRT)
    #expect(fromLF == expected)
    #expect(fromBOMCRLF == expected)
    #expect(fromCR == expected)

    // Cue without numeric index, zero-duration cue, and 3-digit hours
    let noIndexSRT = "00:00:10,000 --> 00:00:10,000\nInstant\n\n100:00:00,000 --> 100:00:01,500\nLong"
    #expect(try SubtitleConverter.srtToWebVTT(noIndexSRT) == "WEBVTT\n\n00:00:10.000 --> 00:00:10.000\nInstant\n\n100:00:00.000 --> 100:00:01.500\nLong\n")
}

@Test func srtToWebVTTRejectsMalformedAndOversizedInputs() throws {
    #expect(throws: SubtitleValidationError.emptyInput) {
        try SubtitleConverter.srtToWebVTT("\u{FEFF}  \r\n\r\n ")
    }

    #expect(throws: SubtitleValidationError.payloadTooLarge) {
        try SubtitleConverter.srtToWebVTT("00:00:00,000 --> 00:00:01,000\nHi", maxBytes: 10)
    }
    #expect(throws: SubtitleValidationError.payloadTooLarge) {
        try SubtitleConverter.srtToWebVTT("00:00:00,000 --> 00:00:01,000\nHi", maxBytes: 0)
    }

    // Double arrow on timing line
    #expect(throws: SubtitleValidationError.malformedSRT(line: 1)) {
        try SubtitleConverter.srtToWebVTT("00:00:01,000 --> 00:00:02,000 --> 00:00:03,000\nBad")
    }

    // Control character in cue payload
    #expect(throws: SubtitleValidationError.malformedSRT(line: 2)) {
        try SubtitleConverter.srtToWebVTT("00:00:01,000 --> 00:00:02,000\nBad\u{0000}Text")
    }

    // Reversed timestamps
    #expect(throws: SubtitleValidationError.malformedSRT(line: 2)) {
        try SubtitleConverter.srtToWebVTT("1\n00:00:05,000 --> 00:00:04,000\nBackwards")
    }

    // Invalid minutes (>= 60)
    #expect(throws: SubtitleValidationError.malformedSRT(line: 1)) {
        try SubtitleConverter.srtToWebVTT("00:60:00,000 --> 00:61:00,000\nBad time")
    }

    // Missing cue payload
    #expect(throws: SubtitleValidationError.malformedSRT(line: 2)) {
        try SubtitleConverter.srtToWebVTT("1\n00:00:01,000 --> 00:00:02,000")
    }

    // Index-only block
    #expect(throws: SubtitleValidationError.malformedSRT(line: 1)) {
        try SubtitleConverter.srtToWebVTT("1")
    }

    // Cue smuggling with --> in payload
    #expect(throws: SubtitleValidationError.malformedSRT(line: 3)) {
        try SubtitleConverter.srtToWebVTT("1\n00:00:01,000 --> 00:00:02,000\n00:00:03,000 --> 00:00:04,000")
    }
}

@Test func subtitlesKeepUnicodeFormatCharacters() throws {
    // Persian ZWNJ, Hebrew RLM, emoji ZWJ sequence.
    for text in ["می\u{200C}خواهم", "שלום\u{200F}!", "\u{1F468}\u{200D}\u{1F469}\u{200D}\u{1F467}"] {
        let vtt = try SubtitleConverter.srtToWebVTT("00:00:01,000 --> 00:00:02,000\n\(text)")
        #expect(vtt == "WEBVTT\n\n00:00:01.000 --> 00:00:02.000\n\(text)\n")
        let track = try SubtitleTrack(url: URL(string: "https://example.org/sub.vtt")!, language: "en", label: text)
        #expect(track.label == text)
    }
}

@Test func cueTextEscapesLiteralsAndKeepsSupportedTags() throws {
    func cue(_ text: String) throws -> String {
        let vtt = try SubtitleConverter.srtToWebVTT("00:00:01,000 --> 00:00:02,000\n\(text)")
        return String(vtt.dropFirst("WEBVTT\n\n00:00:01.000 --> 00:00:02.000\n".count).dropLast())
    }
    #expect(try cue("I <3 you") == "I &lt;3 you")
    #expect(try cue("a < b > c & d") == "a &lt; b &gt; c &amp; d")
    #expect(try cue("<i>Hi</i> <B>there</B>") == "<i>Hi</i> <b>there</b>")
    #expect(try cue("I <3 <i>you</i>") == "I &lt;3 <i>you</i>")
    #expect(try cue("<font color=\"red\">Red</font>") == "Red")
    // Dropped tags must not form a blank line or a cue arrow.
    #expect(try cue("One\n<font></font>\nTwo") == "One\nTwo")
    #expect(try cue("--<font>>") == "--&gt;")
}

@Test func subtitleTrackDescriptionsRedactSignedURLs() throws {
    let track = try SubtitleTrack(url: URL(string: "https://cdn.example.org/private/en.vtt?token=secret")!, language: "en", label: "English")
    for rendered in ["\(track)", String(reflecting: track), "\([track])"] {
        #expect(!rendered.contains("secret"))
        #expect(!rendered.contains("/private/"))
    }
}

@Test(.timeLimit(.minutes(1))) func longRunsOfAngleBracketsStayLinear() throws {
    let count = 400_000
    let run = String(repeating: "<", count: count)
    for (payload, suffix) in [(run, ""), (run + ">", "&gt;")] {
        let vtt = try SubtitleConverter.srtToWebVTT("00:00:01,000 --> 00:00:02,000\n" + payload)
        // Every bracket is literal, including the last "<" before ">", which is not a supported tag.
        #expect(vtt.hasSuffix(String(repeating: "&lt;", count: 3) + suffix + "\n"))
        #expect(vtt.utf8.count > count * 4)
    }
}

@Test func subtitleCueParsingSupportsSRTAndWebVTT() throws {
    let srt = """
    1
    00:00:01,000 --> 00:00:03,500
    <i>Hello</i> world
    """
    let srtCues = try SubtitleConverter.cues(from: srt, format: .srt)
    #expect(srtCues == [SubtitleCue(startSeconds: 1.0, endSeconds: 3.5, text: "Hello world")])

    let vtt = """
    WEBVTT

    NOTE comment

    00:05.250 --> 00:08.000 align:middle
    Line &amp; one
    """
    let vttCues = try SubtitleConverter.cues(from: vtt, format: .vtt)
    #expect(vttCues == [SubtitleCue(startSeconds: 5.25, endSeconds: 8.0, text: "Line & one")])
}

@Test func malformedWebVTTCuesDoNotDropTheirNeighbours() throws {
    let vtt = """
    WEBVTT

    first
    59:59.999 --> 01:00:00.000
    Hour boundary

    00:60.000 --> 00:61.000
    Seconds out of range

    00:09.000 --> 00:08.000
    Reversed

    00:10.00 --> 00:11.000
    Two-digit fraction

    00:12.000 --> 00:12.000
    Instant

    00:13.000 --> 00:14.000

    100:00:00.000 --> 100:00:01.500
    Long
    """
    let cues = try SubtitleConverter.cues(from: vtt, format: .vtt)
    #expect(cues == [
        SubtitleCue(startSeconds: 3599.999, endSeconds: 3600, text: "Hour boundary"),
        SubtitleCue(startSeconds: 12, endSeconds: 12, text: "Instant"),
        SubtitleCue(startSeconds: 360_000, endSeconds: 360_001.5, text: "Long")
    ])
}

@Test(arguments: ["Type &lt;b&gt; for bold", "&amp;", "a < b & c > d"])
func literalCueTextSurvivesConversionAndParsing(text: String) throws {
    let cues = try SubtitleConverter.cues(from: "00:00:01,000 --> 00:00:02,000\n\(text)", format: .srt)
    #expect(cues.map(\.text) == [text])
}

@Test func webVTTCueIdentifiersThatStartLikeBlockKeywordsStillYieldCues() {
    let vtt = """
    WEBVTT - made by a tool

    NOTE a comment
    that spans lines

    STYLE
    ::cue { color: red }

    REGION
    id:r1

    NOTE1
    00:00:01.000 --> 00:00:02.000
    first

    Region-2
    00:00:03.000 --> 00:00:04.000
    second

    WEBVTT-cue
    00:00:05.000 --> 00:00:06.000
    third

    STYLED
    00:00:07.000 --> 00:00:08.000
    fourth
    """
    let cues = SubtitleConverter.parseWebVTTCues(vtt)
    #expect(cues.map(\.text) == ["first", "second", "third", "fourth"])
    #expect(cues.map(\.startSeconds) == [1, 3, 5, 7])
}

@Test func activeCueTextUsesBinarySearchAcrossLargeAndOverlappingCues() {
    #expect(SubtitleConverter.activeCueText(at: 1.0, in: []) == nil)

    let largeCues = (0..<2000).map { idx in
        SubtitleCue(startSeconds: Double(idx * 2), endSeconds: Double(idx * 2) + 1.5, text: "Cue \(idx)")
    }
    #expect(SubtitleConverter.activeCueText(at: .nan, in: largeCues) == nil)
    #expect(SubtitleConverter.activeCueText(at: -1, in: largeCues) == nil)
    #expect(SubtitleConverter.activeCueText(at: 0.0, in: largeCues) == "Cue 0")
    #expect(SubtitleConverter.activeCueText(at: 1.5, in: largeCues) == "Cue 0")
    #expect(SubtitleConverter.activeCueText(at: 1.75, in: largeCues) == nil)
    #expect(SubtitleConverter.activeCueText(at: 2500.5, in: largeCues) == "Cue 1250")
    #expect(SubtitleConverter.activeCueText(at: 3999.0, in: largeCues) == "Cue 1999")
    #expect(SubtitleConverter.activeCueText(at: 4005.0, in: largeCues) == nil)

    let overlapping = [
        SubtitleCue(startSeconds: 1.0, endSeconds: 5.0, text: "Earlier"),
        SubtitleCue(startSeconds: 2.0, endSeconds: 4.0, text: "Later")
    ]
    #expect(SubtitleConverter.activeCueText(at: 3.0, in: overlapping) == "Earlier")
    #expect(SubtitleConverter.activeCueText(at: 4.5, in: overlapping) == "Earlier")

    // Contiguous back-to-back cues (end == next.start) stay O(log N) and preserve earliest tie-break.
    let contiguous = (0..<2000).map { idx in
        SubtitleCue(startSeconds: Double(idx * 2), endSeconds: Double((idx + 1) * 2), text: "Contiguous \(idx)")
    }
    #expect(SubtitleConverter.activeCueText(at: 3999.0, in: contiguous) == "Contiguous 1999")
    #expect(SubtitleConverter.activeCueText(at: 4.0, in: contiguous) == "Contiguous 1")
    #expect(SubtitleConverter.activeCueText(at: 4001.0, in: contiguous) == nil)
}

@Test func webVTTEntitiesAndTagsDecodeWithoutDoubleUnescaping() {
    let vtt = """
    WEBVTT

    00:00:01.000 --> 00:00:02.000
    &amp;lt;b&amp;gt; &lt;i&gt;Hello&nbsp;World&lt;/i&gt; &unknown;

    00:00:03.000 --> 00:00:04.000
    <c.yellow>Plain <b>styled</b> text</c> &amp; emoji 🎬
    """
    let cues = SubtitleConverter.parseWebVTTCues(vtt)
    #expect(cues == [
        SubtitleCue(startSeconds: 1.0, endSeconds: 2.0, text: "&lt;b&gt; <i>Hello World</i> &unknown;"),
        SubtitleCue(startSeconds: 3.0, endSeconds: 4.0, text: "Plain styled text & emoji 🎬")
    ])
}
