import Foundation

/// Sample videos bundled with both apps, so playback can be tried offline without a server or second device.
///
/// Clips travel through the queue and receiver commands as ordinary HTTPS sources on a reserved host
/// that never resolves (RFC 2606). Only the player swaps in the bundled file, just before loading.
public enum DemoMedia {
    static let host = "openscreen-demo.example"

    public enum Clip: String, CaseIterable, Identifiable, Sendable {
        // Raw values are the bundled file names. See scripts/generate-demo-media.py.
        case aurora = "demo-aurora"
        case fractal = "demo-fractal"
        case cells = "demo-cells"
        case testCard = "demo-testcard"

        public var id: String { rawValue }
        public var title: String {
            switch self {
            case .aurora: "Sample: Aurora"
            case .fractal: "Sample: Fractal"
            case .cells: "Sample: Cells"
            case .testCard: "Sample: Test Card"
            }
        }
        public var url: URL { URL(string: "https://\(DemoMedia.host)/\(rawValue).mp4")! }

        public func candidate() throws -> MediaCandidate {
            try MediaCandidate(url: url, pageURL: url, title: title, source: "Bundled sample", height: 360)
        }
    }

    public static func clip(for url: URL) -> Clip? { Clip.allCases.first { $0.url == url } }

    /// The bundled file for a sample URL. Every other URL is returned unchanged.
    public static func playbackURL(for url: URL, in bundle: Bundle = .main) -> URL {
        guard let clip = clip(for: url) else { return url }
        return bundle.url(forResource: clip.rawValue, withExtension: "mp4") ?? url
    }
}
