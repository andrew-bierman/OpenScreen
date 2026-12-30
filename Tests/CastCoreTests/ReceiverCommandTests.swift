import Foundation
import Testing
@testable import CastCore

@Suite("ReceiverCommand and MediaValidationError")
struct ReceiverCommandTests {
    @Test func allCommandsRoundTripThroughJSON() throws {
        let url = URL(string: "https://example.org/video.m3u8")!
        let id = UUID()
        let commands: [ReceiverCommand] = [
            .load(url, title: "Main"),
            .enqueue(url, title: "Up Next"),
            .addView(url, title: "Cam 1"),
            .removeView(id),
            .focusAudio(id),
            .expandView(id),
            .retryView(id),
            .restoreGrid,
            .exitMultiview,
            .next,
            .retryCurrent,
            .removeCurrent,
            .playItem(id),
            .removeItem(id),
            .selectSubtitle(3, itemID: id),
            .selectSubtitle(nil, itemID: id),
            .play,
            .pause,
            .seek(120.5),
            .stop,
            .status
        ]

        let encoder = JSONEncoder()
        let decoder = JSONDecoder()
        for command in commands {
            let data = try encoder.encode(command)
            let decoded = try decoder.decode(ReceiverCommand.self, from: data)
            #expect(decoded == command)
        }
    }

    @Test func invalidJSONPayloadsThrowDecodingError() {
        let decoder = JSONDecoder()
        let payloads = [
            "",
            "{}",
            "[]",
            "{\"unknownCommand\":{}}",
            "{\"seek\":{\"_0\":\"not-a-number\"}}",
            "{\"load\":{\"_0\":null,\"title\":\"Test\"}}",
            "{\"removeView\":{\"_0\":\"not-a-uuid\"}}"
        ]

        for payload in payloads {
            let data = Data(payload.utf8)
            #expect(throws: DecodingError.self) {
                _ = try decoder.decode(ReceiverCommand.self, from: data)
            }
        }
    }

    @Test func urlAndTitleValidationBoundariesForMediaCommands() {
        let validURL = URL(string: "https://example.org/stream.m3u8")!
        let invalidScheme = URL(string: "ftp://example.org/stream.m3u8")!
        let credentialURL = URL(string: "https://user:pass@example.org/stream.m3u8")!

        let maxTitle = String(repeating: "a", count: 2048)
        let overTitle = String(repeating: "a", count: 2049)
        // 683 3-byte UTF-8 characters = 2049 UTF-8 bytes (char count < 2048, byte count > 2048)
        let multiByteOverTitle = String(repeating: "\u{20AC}", count: 683)

        let factories: [(URL, String) -> ReceiverCommand] = [
            { ReceiverCommand.load($0, title: $1) },
            { ReceiverCommand.enqueue($0, title: $1) },
            { ReceiverCommand.addView($0, title: $1) }
        ]
        for makeCommand in factories {
            #expect(makeCommand(validURL, maxTitle).isValid)
            #expect(!makeCommand(validURL, overTitle).isValid)
            #expect(!makeCommand(validURL, multiByteOverTitle).isValid)
            #expect(!makeCommand(invalidScheme, "Valid").isValid)
            #expect(!makeCommand(credentialURL, "Valid").isValid)
        }
    }

    @Test func seekPositionValidationBoundaries() {
        #expect(ReceiverCommand.seek(0).isValid)
        #expect(ReceiverCommand.seek(42.25).isValid)
        #expect(ReceiverCommand.seek(31_536_000).isValid)

        #expect(!ReceiverCommand.seek(-0.001).isValid)
        #expect(!ReceiverCommand.seek(-100).isValid)
        #expect(!ReceiverCommand.seek(31_536_000.1).isValid)
        #expect(!ReceiverCommand.seek(.infinity).isValid)
        #expect(!ReceiverCommand.seek(-.infinity).isValid)
        #expect(!ReceiverCommand.seek(.nan).isValid)
    }

    @Test func subtitleIndexStaysWithinTheTracksOneCommandCanCarry() {
        #expect(ReceiverCommand.selectSubtitle(0, itemID: UUID()).isValid)
        #expect(ReceiverCommand.selectSubtitle(15, itemID: UUID()).isValid)
        #expect(!ReceiverCommand.selectSubtitle(-1, itemID: UUID()).isValid)
        #expect(!ReceiverCommand.selectSubtitle(16, itemID: UUID()).isValid)
    }

    @Test func parameterlessAndViewCommandsAreAlwaysValid() {
        let id = UUID()
        let alwaysValid: [ReceiverCommand] = [
            .removeView(id), .focusAudio(id), .expandView(id), .retryView(id),
            .restoreGrid, .exitMultiview, .next, .retryCurrent, .removeCurrent,
            .playItem(id), .removeItem(id), .selectSubtitle(nil, itemID: id), .play, .pause, .stop, .status
        ]
        for command in alwaysValid {
            #expect(command.isValid)
        }
    }

    @Test func mediaCandidateThrowsSpecificValidationErrors() throws {
        let validURL = URL(string: "https://example.org/video.mp4")!
        let validPage = URL(string: "https://example.org")!

        #expect(throws: MediaValidationError.unsupportedURL) {
            try MediaCandidate(url: URL(string: "file:///tmp/video.mp4")!, pageURL: validPage, title: "Bad")
        }
        #expect(throws: MediaValidationError.unsupportedURL) {
            try MediaCandidate(url: validURL, pageURL: URL(string: "https://u:p@example.org")!, title: "Bad Page")
        }
        #expect(throws: MediaValidationError.invalidMetadata) {
            try MediaCandidate(url: validURL, pageURL: validPage, title: String(repeating: "x", count: 2049))
        }
        #expect(throws: MediaValidationError.invalidMetadata) {
            try MediaCandidate(url: validURL, pageURL: validPage, title: "Ok", source: String(repeating: "s", count: 129))
        }

        // Exact boundary values succeed and clamp height outside 1...16384.
        let boundary = try MediaCandidate(
            url: validURL,
            pageURL: validPage,
            title: String(repeating: "x", count: 2048),
            source: String(repeating: "s", count: 128),
            height: 0
        )
        #expect(boundary.height == nil)
        #expect(boundary.kind == .progressive)

        let tooTall = try MediaCandidate(url: validURL, pageURL: validPage, title: "Tall", height: 16385)
        #expect(tooTall.height == nil)

        let maxHeight = try MediaCandidate(url: validURL, pageURL: validPage, title: "Max", height: 16384)
        #expect(maxHeight.height == 16384)
        #expect(maxHeight.qualityLabel == "16384p")
    }

    @Test func receiverSubtitleIsValidMatchesSubtitleTrackConstructionAcrossBoundaries() {
        let vttURL = URL(string: "https://example.org/captions/en.vtt?sig=1")!
        let upperSRTURL = URL(string: "https://example.org/captions/es.SRT")!
        let noExtURL = URL(string: "https://example.org/captions/stream")!
        let badSchemeURL = URL(string: "ftp://example.org/captions/en.vtt")!
        let credentialURL = URL(string: "https://user:pass@example.org/en.vtt")!

        let maxTag = "en-" + String(repeating: "1234567-", count: 7) + "12345" // 64 bytes
        let overTag = maxTag + "6" // 65 bytes
        let maxLabel = String(repeating: "a", count: SubtitleTrack.maxLabelBytes)
        let overLabel = String(repeating: "a", count: SubtitleTrack.maxLabelBytes + 1)

        let cases: [ReceiverSubtitle] = [
            // Format & URL cases
            ReceiverSubtitle(url: vttURL, language: "en", label: "English"),
            ReceiverSubtitle(url: upperSRTURL, language: "es-419", label: "Español"),
            ReceiverSubtitle(url: noExtURL, language: "en-US", label: "English", format: "vtt"),
            ReceiverSubtitle(url: noExtURL, language: "en-US", label: "English", format: "srt"),
            ReceiverSubtitle(url: noExtURL, language: "en-US", label: "English", format: nil),
            ReceiverSubtitle(url: noExtURL, language: "en-US", label: "English", format: "ass"),
            ReceiverSubtitle(url: vttURL, language: "en-US", label: "English", format: "bogus"),
            ReceiverSubtitle(url: badSchemeURL, language: "en", label: "English", format: "vtt"),
            ReceiverSubtitle(url: credentialURL, language: "en", label: "English", format: "vtt"),

            // Language tag whitespace, BCP-47 structure, and byte-length boundaries
            ReceiverSubtitle(url: vttURL, language: "  en-US \n\t", label: "English"),
            ReceiverSubtitle(url: vttURL, language: "\u{00A0}zh-Hans-CN\u{00A0}", label: "中文"),
            ReceiverSubtitle(url: vttURL, language: "eng-x-custom-12345678", label: "Custom"),
            ReceiverSubtitle(url: vttURL, language: maxTag, label: "Max Tag"),
            ReceiverSubtitle(url: vttURL, language: overTag, label: "Over Tag"),
            ReceiverSubtitle(url: vttURL, language: "", label: "Empty"),
            ReceiverSubtitle(url: vttURL, language: "   ", label: "Blank"),
            ReceiverSubtitle(url: vttURL, language: "e", label: "Short Primary"),
            ReceiverSubtitle(url: vttURL, language: "engl", label: "Long Primary"),
            ReceiverSubtitle(url: vttURL, language: "e1", label: "Digit Primary"),
            ReceiverSubtitle(url: vttURL, language: "-en", label: "Leading Hyphen"),
            ReceiverSubtitle(url: vttURL, language: "en-", label: "Trailing Hyphen"),
            ReceiverSubtitle(url: vttURL, language: "en--US", label: "Double Hyphen"),
            ReceiverSubtitle(url: vttURL, language: "en-123456789", label: "Long Subtag"),
            ReceiverSubtitle(url: vttURL, language: "en_US", label: "Underscore"),
            ReceiverSubtitle(url: vttURL, language: "en-é", label: "Non-ASCII Tag"),

            // Label trimming, length, ASCII and Unicode C1 control boundaries
            ReceiverSubtitle(url: vttURL, language: "en", label: ""),
            ReceiverSubtitle(url: vttURL, language: "en", label: " \t\n\u{00A0} "),
            ReceiverSubtitle(url: vttURL, language: "en", label: "\u{00A0}English\u{00A0}"),
            ReceiverSubtitle(url: vttURL, language: "en", label: maxLabel),
            ReceiverSubtitle(url: vttURL, language: "en", label: overLabel),
            ReceiverSubtitle(url: vttURL, language: "en", label: "Bad\u{0007}Bell"),
            ReceiverSubtitle(url: vttURL, language: "en", label: "Bad\u{007F}Del"),
            ReceiverSubtitle(url: vttURL, language: "en", label: "Bad\u{0085}NEL"),
            ReceiverSubtitle(url: vttURL, language: "en", label: "Bad\u{009F}C1"),
            ReceiverSubtitle(url: vttURL, language: "ja", label: "日本語 (CC)")
        ]

        for subtitle in cases {
            #expect(subtitle.isValid == (subtitle.subtitleTrack != nil), "Mismatch for \(subtitle)")
        }

        let validSub = ReceiverSubtitle(url: vttURL, language: "en-US", label: "English")
        let invalidSub = ReceiverSubtitle(url: vttURL, language: "en-", label: "Broken")
        let mediaURL = URL(string: "https://example.org/video.m3u8")!
        #expect(ReceiverCommand.load(mediaURL, title: "OK", subtitles: [validSub]).isValid)
        #expect(!ReceiverCommand.load(mediaURL, title: "Bad", subtitles: [validSub, invalidSub]).isValid)
        #expect(!ReceiverCommand.enqueue(mediaURL, title: "Too many", subtitles: Array(repeating: validSub, count: 17)).isValid)
    }

    @Test func receiverWireLimitFitsMatchesExactEncodedCeiling() {
        let base = URL(string: "https://example.org/watch/")!
        let url = URL(string: "https://example.org/video.m3u8")!
        let relativeURL = URL(string: "video.m3u8", relativeTo: base)!
        let id = UUID()
        let subtitle = ReceiverSubtitle(url: URL(string: "https://example.org/en.vtt")!, language: "en", label: "English", format: "vtt")

        // Worst-case 6x JSON escaping (2048 control bytes -> 12,288 escaped bytes) crossing the 15,360 ceiling.
        let controlTitle = String(repeating: "\u{0001}", count: 2048)
        let justUnderURL = URL(string: "https://example.org/v?" + String(repeating: "a", count: 2900))!
        let boundaryURL = URL(string: "https://example.org/v?" + String(repeating: "a", count: 3100))!
        let hugeURL = URL(string: "https://example.org/v?" + String(repeating: "a", count: 15_500))!

        let commands: [ReceiverCommand] = [
            .play, .pause, .stop, .status, .next, .retryCurrent, .removeCurrent,
            .restoreGrid, .exitMultiview,
            .removeView(id), .focusAudio(id), .expandView(id), .retryView(id),
            .playItem(id), .removeItem(id),
            .selectSubtitle(nil, itemID: id), .selectSubtitle(15, itemID: id), .selectSubtitle(16, itemID: id),
            .seek(0), .seek(31_536_000), .seek(-1), .seek(.nan),
            .addView(url, title: "Cam 1"),
            .addView(relativeURL, title: "Relative Cam"),
            .addView(justUnderURL, title: controlTitle),
            .addView(boundaryURL, title: controlTitle),
            .addView(hugeURL, title: "Oversized"),
            .load(url, title: "Short", subtitles: [subtitle]),
            .load(relativeURL, title: "Relative", subtitles: [subtitle]),
            .load(justUnderURL, title: controlTitle, subtitles: [subtitle]),
            .enqueue(url, title: controlTitle, subtitles: Array(repeating: subtitle, count: 16)),
            .enqueue(boundaryURL, title: controlTitle, subtitles: Array(repeating: subtitle, count: 8)),
            .load(hugeURL, title: "Too Large")
        ]

        for command in commands {
            let exactFits = command.isValid && (
                ReceiverWireLimit.encodedSize(of: command).map {
                    $0 + ReceiverWireLimit.envelopeReserve <= ReceiverWireLimit.maximum
                } ?? false
            )
            #expect(ReceiverWireLimit.fits(command) == exactFits, "fits() diverged for \(command)")
        }
    }
}
