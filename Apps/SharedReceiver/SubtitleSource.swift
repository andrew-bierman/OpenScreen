import CastCore
import Foundation

/// Fetches subtitle text for both players. `SubtitleFetcher` allows only public https hosts.
@MainActor
enum SubtitleSource {
    #if DEBUG && targetEnvironment(simulator)
    /// Lets a test load captions from the fixture server on this Mac. Release and device builds do not contain it.
    static var allowsLocalFixtures = ProcessInfo.processInfo.arguments.contains("--fixture-subtitles")
    #endif

    static func text(from url: URL) async throws -> String {
        #if DEBUG && targetEnvironment(simulator)
        if allowsLocalFixtures, url.scheme == "http", url.host() == "127.0.0.1", url.port == 8765 {
            let (data, _) = try await URLSession.shared.data(from: url)
            return String(decoding: data, as: UTF8.self)
        }
        #endif
        return try await SubtitleFetcher.fetchText(from: url)
    }
}
