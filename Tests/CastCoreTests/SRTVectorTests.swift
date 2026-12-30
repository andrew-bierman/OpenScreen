import Foundation
import Testing
@testable import CastCore

/// Replays `Fixtures/Protocol/srt-conversion.json`, which `WebReceiver` also replays, so that a caption file
/// looks the same on every receiver.
@Suite("SRT conversion vectors")
struct SRTVectorTests {
    private struct Case: Decodable {
        let name: String
        let srt: String
        let webVTT: String?
        let error: String?
        let line: Int?
    }

    private struct Fixture: Decodable {
        let cases: [Case]
    }

    @Test func converterMatchesSharedVectors() throws {
        let url = URL(fileURLWithPath: #filePath)
            .deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
            .appendingPathComponent("Fixtures/Protocol/srt-conversion.json")
        let fixture = try JSONDecoder().decode(Fixture.self, from: Data(contentsOf: url))
        #expect(!fixture.cases.isEmpty)

        for vector in fixture.cases {
            let label = Comment(rawValue: vector.name)
            guard let error = vector.error else {
                #expect(try SubtitleConverter.srtToWebVTT(vector.srt) == vector.webVTT, label)
                continue
            }
            let expected: SubtitleValidationError
            switch error {
            case "emptyInput": expected = .emptyInput
            case "malformedSRT": expected = .malformedSRT(line: try #require(vector.line, label))
            default:
                Issue.record("Unknown error \(error) in \(vector.name)")
                continue
            }
            #expect(throws: expected, label) { try SubtitleConverter.srtToWebVTT(vector.srt) }
        }
    }
}
