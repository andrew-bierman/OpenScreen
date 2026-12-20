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
    public var qualityLabel: String { height.map { "\($0)p" } ?? (kind == .hls ? "Adaptive HLS" : kind.rawValue.capitalized) }
    public init(url: URL, pageURL: URL, title: String, kind: MediaKind? = nil, source: String = "Page video", height: Int? = nil, isPrivate: Bool = false, subtitles: [SubtitleTrack] = []) throws {
        guard SafeURL.isNetworkMedia(url), SafeURL.isNetworkMedia(pageURL) else { throw MediaValidationError.unsupportedURL }
        guard title.utf8.count <= 2048, source.utf8.count <= 128 else { throw MediaValidationError.invalidMetadata }
        self.url = url; self.pageURL = pageURL; self.title = title; self.source = source
        self.height = height.flatMap { $0 > 0 && $0 <= 16384 ? $0 : nil }; self.isPrivate = isPrivate; self.subtitles = subtitles
        self.kind = kind ?? (url.pathExtension.lowercased() == "m3u8" ? .hls : ["mp4", "m4v", "mov"].contains(url.pathExtension.lowercased()) ? .progressive : url.pathExtension.lowercased() == "mpd" ? .dash : .unknown)
    }
}
