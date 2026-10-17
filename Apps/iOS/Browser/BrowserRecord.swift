import Foundation
import CastCore

struct BrowserRecord: Codable, Identifiable, Equatable {
    let id: UUID
    let url: URL
    let title: String

    init?(url: URL, title: String) {
        guard SafeURL.isNetworkMedia(url), var parts = URLComponents(url: url, resolvingAgainstBaseURL: false) else { return nil }
        // Persistence is intentionally lossy: query/fragment may contain bearer credentials.
        parts.query = nil
        parts.fragment = nil
        guard let sanitized = parts.url else { return nil }
        self.id = UUID()
        self.url = sanitized
        self.title = String(title.prefix(256))
    }
}
