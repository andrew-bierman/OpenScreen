import Foundation
public struct MediaCandidate: Identifiable, Equatable, Sendable, CustomStringConvertible, CustomDebugStringConvertible {
    // Deliberately not Codable: signed URLs are session-only data.
    public let url: URL
    public let pageURL: URL
    public let title: String
    public let kind: MediaKind
    public let source: String
    public let height: Int?
    public let isPrivate: Bool
    public let subtitles: [SubtitleTrack]
    public var id: String { url.absoluteString }
    public var safeDescription: String { SafeURL.display(url) }
    public var description: String { "\(safeDescription) [\(kind.rawValue), private: \(isPrivate)]" }
    public var debugDescription: String { description }
    public var qualityLabel: String {
        if let height { return "\(height)p" }
        switch kind {
        case .hls: return "Adaptive HLS"
        case .progressive: return "Progressive"
        case .dash: return "Dash"
        case .unknown: return "Unknown"
        }
    }
    public init(url: URL, pageURL: URL, title: String, kind: MediaKind? = nil, source: String = "Page video", height: Int? = nil, isPrivate: Bool = false, subtitles: [SubtitleTrack] = []) throws {
        guard SafeURL.isNetworkMedia(url), SafeURL.isNetworkMedia(pageURL) else { throw MediaValidationError.unsupportedURL }
        guard title.utf8.count <= 2048, source.utf8.count <= 128 else { throw MediaValidationError.invalidMetadata }
        self.url = url; self.pageURL = pageURL; self.title = title; self.source = source
        self.height = height.flatMap { $0 > 0 && $0 <= 16384 ? $0 : nil }; self.isPrivate = isPrivate; self.subtitles = subtitles
        self.kind = kind ?? Self.inferKind(from: url)
    }

    private static func inferKind(from url: URL) -> MediaKind {
        let ext = url.pathExtension
        let utf8 = ext.utf8
        switch utf8.count {
        case 4:
            return equalsASCII(utf8, "m3u8") ? .hls : .unknown
        case 3:
            if equalsASCII(utf8, "mp4") || equalsASCII(utf8, "m4v") || equalsASCII(utf8, "mov") {
                return .progressive
            }
            if equalsASCII(utf8, "mpd") {
                return .dash
            }
            return .unknown
        default:
            return .unknown
        }
    }

    private static func equalsASCII(_ utf8: String.UTF8View, _ lowercased: StaticString) -> Bool {
        lowercased.withUTF8Buffer { expected in
            var index = 0
            for byte in utf8 {
                let folded = (byte >= 65 && byte <= 90) ? byte &+ 32 : byte
                if folded != expected[index] { return false }
                index &+= 1
            }
            return true
        }
    }
}
