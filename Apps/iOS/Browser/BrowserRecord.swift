import Foundation
import CastCore

struct BrowserRecord: Codable, Identifiable, Equatable {
    let id: UUID
    let url: URL
    let title: String
    /// Precomputed display/search strings to avoid repeated URL formatting during filtering and list rendering.
    let absoluteURLString: String
    let displayHost: String?
    let displayTitle: String

    private enum CodingKeys: String, CodingKey {
        case id, url, title
    }

    init?(url: URL, title: String) {
        guard let sanitized = Self.sanitize(url) else { return nil }
        let sanitizedTitle = Self.sanitizeTitle(title)
        self.id = UUID()
        self.url = sanitized
        self.title = sanitizedTitle
        self.absoluteURLString = sanitized.absoluteString
        self.displayHost = sanitized.host
        self.displayTitle = sanitizedTitle.isEmpty ? (sanitized.host ?? "Website") : sanitizedTitle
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
        let sanitizedTitle = Self.sanitizeTitle(rawTitle)
        self.id = id
        self.url = sanitized
        self.title = sanitizedTitle
        self.absoluteURLString = sanitized.absoluteString
        self.displayHost = sanitized.host
        self.displayTitle = sanitizedTitle.isEmpty ? (sanitized.host ?? "Website") : sanitizedTitle
    }

    static func == (lhs: BrowserRecord, rhs: BrowserRecord) -> Bool {
        lhs.id == rhs.id && lhs.url == rhs.url && lhs.title == rhs.title
    }

    func matches(query: String) -> Bool {
        title.localizedCaseInsensitiveContains(query)
            || absoluteURLString.localizedCaseInsensitiveContains(query)
    }

    /// Persistence is intentionally lossy: query/fragment may contain bearer credentials,
    /// so only reviewed non-secret query keys on known hosts survive (see SavedAddressPolicy).
    private static func sanitize(_ url: URL) -> URL? {
        SavedAddressPolicy.sanitize(url)
    }

    private static func sanitizeTitle(_ title: String) -> String {
        String(title.prefix(256))
    }
}
