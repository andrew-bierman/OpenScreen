import Foundation
import CastCore

struct BrowserRecord: Codable, Identifiable, Equatable {
    let id: UUID
    let url: URL
    let title: String

    private enum CodingKeys: String, CodingKey {
        case id, url, title
    }

    init?(url: URL, title: String) {
        guard let sanitized = Self.sanitize(url) else { return nil }
        self.id = UUID()
        self.url = sanitized
        self.title = Self.sanitizeTitle(title)
    }

    init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        let id = try container.decode(UUID.self, forKey: .id)
        let rawURL = try container.decode(URL.self, forKey: .url)
        let rawTitle = try container.decode(String.self, forKey: .title)
        guard let sanitized = Self.sanitize(rawURL) else {
            throw DecodingError.dataCorruptedError(
                forKey: .url,
                in: container,
                debugDescription: "BrowserRecord URL must be a valid HTTP/HTTPS media URL without credentials"
            )
        }
        self.id = id
        self.url = sanitized
        self.title = Self.sanitizeTitle(rawTitle)
    }

    private static func sanitize(_ url: URL) -> URL? {
        guard SafeURL.isNetworkMedia(url), var parts = URLComponents(url: url, resolvingAgainstBaseURL: false) else { return nil }
        // Persistence is intentionally lossy: query/fragment may contain bearer credentials.
        parts.query = nil
        parts.fragment = nil
        return parts.url
    }

    private static func sanitizeTitle(_ title: String) -> String {
        String(title.prefix(256))
    }
}
