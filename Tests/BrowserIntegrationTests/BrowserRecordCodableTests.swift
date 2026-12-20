import XCTest
@testable import OpenScreen

final class BrowserRecordCodableTests: XCTestCase {
    private let decoder = JSONDecoder()
    private let encoder = JSONEncoder()

    func testValidRecordRoundTripsAndPreservesID() throws {
        let original = try XCTUnwrap(BrowserRecord(
            url: try XCTUnwrap(URL(string: "https://example.com/watch/123")),
            title: "Sample Cinema"
        ))
        let data = try encoder.encode(original)
        let decoded = try decoder.decode(BrowserRecord.self, from: data)
        XCTAssertEqual(decoded, original)
        XCTAssertEqual(decoded.id, original.id)
        XCTAssertEqual(decoded.url.absoluteString, "https://example.com/watch/123")
        XCTAssertEqual(decoded.title, "Sample Cinema")
    }

    func testDecodeStripsQueryAndFragment() throws {
        let id = UUID()
        let json = """
        {"id":"\(id.uuidString)","url":"https://example.com/video?token=secret&exp=999#t=42","title":"Video"}
        """
        let decoded = try decoder.decode(BrowserRecord.self, from: Data(json.utf8))
        XCTAssertEqual(decoded.id, id)
        XCTAssertEqual(decoded.url.absoluteString, "https://example.com/video")
        XCTAssertEqual(decoded.title, "Video")
    }

    func testDecodeTruncatesTitleTo256Characters() throws {
        let id = UUID()
        let longTitle = String(repeating: "a", count: 300)
        let json = """
        {"id":"\(id.uuidString)","url":"https://example.com/video","title":"\(longTitle)"}
        """
        let decoded = try decoder.decode(BrowserRecord.self, from: Data(json.utf8))
        XCTAssertEqual(decoded.title.count, 256)
        XCTAssertEqual(decoded.title, String(repeating: "a", count: 256))
    }

    func testDecodeRejectsUnsafeURLsCredentialsAndEmptyHosts() throws {
        let overLimitURL = "https://example.com/" + String(repeating: "x", count: 8200)
        let invalidURLs = [
            "javascript:alert(1)",
            "file:///etc/passwd",
            "data:text/html,<script>alert(1)</script>",
            "openscreen://external-action",
            "https://user:secret@example.com/video",
            "https://user@example.com/video",
            "https:///video",
            "/relative/path",
            overLimitURL,
        ]

        for rawURL in invalidURLs {
            let json = """
            {"id":"\(UUID().uuidString)","url":"\(rawURL)","title":"Unsafe"}
            """
            XCTAssertThrowsError(
                try decoder.decode(BrowserRecord.self, from: Data(json.utf8)),
                "Expected DecodingError.dataCorrupted for \(rawURL)"
            ) { error in
                guard case DecodingError.dataCorrupted(let context) = error else {
                    return XCTFail("Expected DecodingError.dataCorrupted for \(rawURL), got \(error)")
                }
                XCTAssertEqual(context.codingPath.map(\.stringValue), ["url"])
            }
        }
    }
}
