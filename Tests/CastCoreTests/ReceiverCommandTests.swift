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
}
