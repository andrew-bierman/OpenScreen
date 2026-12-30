import Foundation

public struct ReceiverSubtitle: Codable, Equatable, Sendable, CustomStringConvertible, CustomDebugStringConvertible {
    public let url: URL
    public let language: String
    public let label: String
    public let format: String?

    public init(url: URL, language: String, label: String, format: String? = nil) {
        self.url = url
        self.language = language
        self.label = label
        self.format = format
    }

    public init(track: SubtitleTrack) {
        self.url = track.url
        self.language = track.language
        self.label = track.label
        self.format = track.format.rawValue
    }

    public var subtitleTrack: SubtitleTrack? {
        let resolvedFormat = format.flatMap(SubtitleFormat.init(rawValue:))
        return try? SubtitleTrack(url: url, language: language, label: label, format: resolvedFormat)
    }

    /// Zero-allocation equivalent of `subtitleTrack != nil` used on command validation hot paths.
    public var isValid: Bool {
        SafeURL.isNetworkMedia(url)
            && Self.hasSupportedFormat(format, url: url)
            && Self.isValidLanguageTag(language)
            && Self.isValidLabel(label)
    }

    private static func hasSupportedFormat(_ format: String?, url: URL) -> Bool {
        if let format, format == "vtt" || format == "srt" {
            return true
        }
        let ext = url.pathExtension
        let utf8 = ext.utf8
        guard utf8.count == 3 else { return false }
        var iterator = utf8.makeIterator()
        guard let b0 = iterator.next(), let b1 = iterator.next(), let b2 = iterator.next() else {
            return false
        }
        let c0 = b0 | 0x20
        let c1 = b1 | 0x20
        let c2 = b2 | 0x20
        return (c0 == 0x76 && c1 == 0x74 && c2 == 0x74) // vtt
            || (c0 == 0x73 && c1 == 0x72 && c2 == 0x74) // srt
    }

    private static func trimmedScalarRange(of raw: String) -> Range<String.Index> {
        let scalars = raw.unicodeScalars
        var start = scalars.startIndex
        let endLimit = scalars.endIndex
        while start < endLimit {
            let scalar = scalars[start]
            if scalar.value < 0x80 {
                let byte = UInt8(scalar.value)
                if byte == 0x20 || (byte >= 0x09 && byte <= 0x0D) {
                    start = scalars.index(after: start)
                    continue
                }
                break
            }
            if CharacterSet.whitespacesAndNewlines.contains(scalar) {
                start = scalars.index(after: start)
                continue
            }
            break
        }
        var end = endLimit
        while end > start {
            let prev = scalars.index(before: end)
            let scalar = scalars[prev]
            if scalar.value < 0x80 {
                let byte = UInt8(scalar.value)
                if byte == 0x20 || (byte >= 0x09 && byte <= 0x0D) {
                    end = prev
                    continue
                }
                break
            }
            if CharacterSet.whitespacesAndNewlines.contains(scalar) {
                end = prev
                continue
            }
            break
        }
        return start..<end
    }

    private static func isValidLanguageTag(_ raw: String) -> Bool {
        let range = trimmedScalarRange(of: raw)
        let utf8 = raw.utf8[range]
        guard !utf8.isEmpty, utf8.count <= SubtitleTrack.maxLanguageTagBytes else { return false }

        var isPrimary = true
        var subtagLength = 0
        for byte in utf8 {
            if byte == 0x2D { // '-'
                if isPrimary {
                    guard (2...3).contains(subtagLength) else { return false }
                    isPrimary = false
                } else {
                    guard (1...8).contains(subtagLength) else { return false }
                }
                subtagLength = 0
                continue
            }
            let isLetter = (byte >= 0x41 && byte <= 0x5A) || (byte >= 0x61 && byte <= 0x7A)
            if isPrimary {
                guard isLetter else { return false }
            } else {
                let isDigit = byte >= 0x30 && byte <= 0x39
                guard isLetter || isDigit else { return false }
            }
            subtagLength += 1
        }
        if isPrimary {
            return (2...3).contains(subtagLength)
        }
        return (1...8).contains(subtagLength)
    }

    private static func isValidLabel(_ raw: String) -> Bool {
        let range = trimmedScalarRange(of: raw)
        let utf8 = raw.utf8[range]
        guard !utf8.isEmpty, utf8.count <= SubtitleTrack.maxLabelBytes else { return false }
        var hasNonASCII = false
        for byte in utf8 {
            if byte < 0x20 || byte == 0x7F { return false }
            if byte >= 0x80 { hasNonASCII = true }
        }
        if hasNonASCII {
            for scalar in raw.unicodeScalars[range] {
                if scalar.properties.generalCategory == .control { return false }
            }
        }
        return true
    }

    public var description: String { "\(SafeURL.display(url)) [\(format ?? "auto"), \(language)]" }
    public var debugDescription: String { description }
}

public enum ReceiverCommand: Codable, Equatable, Sendable, CustomStringConvertible, CustomDebugStringConvertible {
    case load(URL, title: String, isPrivate: Bool = false, subtitles: [ReceiverSubtitle] = [])
    case enqueue(URL, title: String, isPrivate: Bool = false, subtitles: [ReceiverSubtitle] = [])
    case addView(URL, title: String, isPrivate: Bool = false)
    case removeView(UUID)
    case focusAudio(UUID)
    case expandView(UUID)
    case retryView(UUID)
    case restoreGrid
    case exitMultiview
    case next
    case retryCurrent
    case removeCurrent
    // Older receivers close the connection on a command they do not know. Send these three only to a
    // receiver whose status includes its queue.
    case playItem(UUID)
    case removeItem(UUID)
    /// An index into the named item's subtitles, or nil for none. It does nothing once another item plays,
    /// so a late choice cannot land on the next video.
    case selectSubtitle(Int?, itemID: UUID)
    case play
    case pause
    case seek(Double)
    case stop
    case status

    private enum CodingKeys: String, CodingKey {
        case load, enqueue, addView, removeView, focusAudio, expandView, retryView
        case restoreGrid, exitMultiview, next, retryCurrent, removeCurrent, play, pause, seek, stop, status
        case playItem, removeItem, selectSubtitle
    }

    private enum MediaPayloadKeys: String, CodingKey {
        case _0, title, isPrivate, subtitles
    }

    private enum SubtitleKeys: String, CodingKey {
        case _0, itemID
    }

    private enum SingleValueKeys: String, CodingKey {
        case _0
    }

    /// Empty command payloads encode as `{}`. A case-less enum cannot be a `CodingKey`.
    private struct EmptyPayload: Codable {}

    public init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        guard container.allKeys.count == 1, let key = container.allKeys.first else {
            throw DecodingError.dataCorrupted(DecodingError.Context(codingPath: decoder.codingPath, debugDescription: "Expected single ReceiverCommand case"))
        }
        switch key {
        case .load:
            let nested = try container.nestedContainer(keyedBy: MediaPayloadKeys.self, forKey: .load)
            self = .load(
                try nested.decode(URL.self, forKey: ._0),
                title: try nested.decode(String.self, forKey: .title),
                isPrivate: try nested.decodeIfPresent(Bool.self, forKey: .isPrivate) ?? false,
                subtitles: try nested.decodeIfPresent([ReceiverSubtitle].self, forKey: .subtitles) ?? []
            )
        case .enqueue:
            let nested = try container.nestedContainer(keyedBy: MediaPayloadKeys.self, forKey: .enqueue)
            self = .enqueue(
                try nested.decode(URL.self, forKey: ._0),
                title: try nested.decode(String.self, forKey: .title),
                isPrivate: try nested.decodeIfPresent(Bool.self, forKey: .isPrivate) ?? false,
                subtitles: try nested.decodeIfPresent([ReceiverSubtitle].self, forKey: .subtitles) ?? []
            )
        case .addView:
            let nested = try container.nestedContainer(keyedBy: MediaPayloadKeys.self, forKey: .addView)
            self = .addView(
                try nested.decode(URL.self, forKey: ._0),
                title: try nested.decode(String.self, forKey: .title),
                isPrivate: try nested.decodeIfPresent(Bool.self, forKey: .isPrivate) ?? false
            )
        case .removeView:
            let nested = try container.nestedContainer(keyedBy: SingleValueKeys.self, forKey: .removeView)
            self = .removeView(try nested.decode(UUID.self, forKey: ._0))
        case .focusAudio:
            let nested = try container.nestedContainer(keyedBy: SingleValueKeys.self, forKey: .focusAudio)
            self = .focusAudio(try nested.decode(UUID.self, forKey: ._0))
        case .expandView:
            let nested = try container.nestedContainer(keyedBy: SingleValueKeys.self, forKey: .expandView)
            self = .expandView(try nested.decode(UUID.self, forKey: ._0))
        case .retryView:
            let nested = try container.nestedContainer(keyedBy: SingleValueKeys.self, forKey: .retryView)
            self = .retryView(try nested.decode(UUID.self, forKey: ._0))
        case .restoreGrid:
            _ = try container.decode(EmptyPayload.self, forKey: .restoreGrid)
            self = .restoreGrid
        case .exitMultiview:
            _ = try container.decode(EmptyPayload.self, forKey: .exitMultiview)
            self = .exitMultiview
        case .next:
            _ = try container.decode(EmptyPayload.self, forKey: .next)
            self = .next
        case .retryCurrent:
            _ = try container.decode(EmptyPayload.self, forKey: .retryCurrent)
            self = .retryCurrent
        case .removeCurrent:
            _ = try container.decode(EmptyPayload.self, forKey: .removeCurrent)
            self = .removeCurrent
        case .playItem:
            let nested = try container.nestedContainer(keyedBy: SingleValueKeys.self, forKey: .playItem)
            self = .playItem(try nested.decode(UUID.self, forKey: ._0))
        case .removeItem:
            let nested = try container.nestedContainer(keyedBy: SingleValueKeys.self, forKey: .removeItem)
            self = .removeItem(try nested.decode(UUID.self, forKey: ._0))
        case .selectSubtitle:
            let nested = try container.nestedContainer(keyedBy: SubtitleKeys.self, forKey: .selectSubtitle)
            self = .selectSubtitle(try nested.decodeIfPresent(Int.self, forKey: ._0), itemID: try nested.decode(UUID.self, forKey: .itemID))
        case .play:
            _ = try container.decode(EmptyPayload.self, forKey: .play)
            self = .play
        case .pause:
            _ = try container.decode(EmptyPayload.self, forKey: .pause)
            self = .pause
        case .seek:
            let nested = try container.nestedContainer(keyedBy: SingleValueKeys.self, forKey: .seek)
            self = .seek(try nested.decode(Double.self, forKey: ._0))
        case .stop:
            _ = try container.decode(EmptyPayload.self, forKey: .stop)
            self = .stop
        case .status:
            _ = try container.decode(EmptyPayload.self, forKey: .status)
            self = .status
        }
    }

    public func encode(to encoder: Encoder) throws {
        var container = encoder.container(keyedBy: CodingKeys.self)
        switch self {
        case .load(let url, let title, let isPrivate, let subtitles):
            var nested = container.nestedContainer(keyedBy: MediaPayloadKeys.self, forKey: .load)
            try nested.encode(url, forKey: ._0)
            try nested.encode(title, forKey: .title)
            if isPrivate { try nested.encode(isPrivate, forKey: .isPrivate) }
            if !subtitles.isEmpty { try nested.encode(subtitles, forKey: .subtitles) }
        case .enqueue(let url, let title, let isPrivate, let subtitles):
            var nested = container.nestedContainer(keyedBy: MediaPayloadKeys.self, forKey: .enqueue)
            try nested.encode(url, forKey: ._0)
            try nested.encode(title, forKey: .title)
            if isPrivate { try nested.encode(isPrivate, forKey: .isPrivate) }
            if !subtitles.isEmpty { try nested.encode(subtitles, forKey: .subtitles) }
        case .addView(let url, let title, let isPrivate):
            var nested = container.nestedContainer(keyedBy: MediaPayloadKeys.self, forKey: .addView)
            try nested.encode(url, forKey: ._0)
            try nested.encode(title, forKey: .title)
            if isPrivate { try nested.encode(isPrivate, forKey: .isPrivate) }
        case .removeView(let id):
            var nested = container.nestedContainer(keyedBy: SingleValueKeys.self, forKey: .removeView)
            try nested.encode(id, forKey: ._0)
        case .focusAudio(let id):
            var nested = container.nestedContainer(keyedBy: SingleValueKeys.self, forKey: .focusAudio)
            try nested.encode(id, forKey: ._0)
        case .expandView(let id):
            var nested = container.nestedContainer(keyedBy: SingleValueKeys.self, forKey: .expandView)
            try nested.encode(id, forKey: ._0)
        case .retryView(let id):
            var nested = container.nestedContainer(keyedBy: SingleValueKeys.self, forKey: .retryView)
            try nested.encode(id, forKey: ._0)
        case .restoreGrid:
            try container.encode(EmptyPayload(), forKey: .restoreGrid)
        case .exitMultiview:
            try container.encode(EmptyPayload(), forKey: .exitMultiview)
        case .next:
            try container.encode(EmptyPayload(), forKey: .next)
        case .retryCurrent:
            try container.encode(EmptyPayload(), forKey: .retryCurrent)
        case .removeCurrent:
            try container.encode(EmptyPayload(), forKey: .removeCurrent)
        case .playItem(let id):
            var nested = container.nestedContainer(keyedBy: SingleValueKeys.self, forKey: .playItem)
            try nested.encode(id, forKey: ._0)
        case .removeItem(let id):
            var nested = container.nestedContainer(keyedBy: SingleValueKeys.self, forKey: .removeItem)
            try nested.encode(id, forKey: ._0)
        case .selectSubtitle(let index, let itemID):
            var nested = container.nestedContainer(keyedBy: SubtitleKeys.self, forKey: .selectSubtitle)
            try nested.encodeIfPresent(index, forKey: ._0)
            try nested.encode(itemID, forKey: .itemID)
        case .play:
            try container.encode(EmptyPayload(), forKey: .play)
        case .pause:
            try container.encode(EmptyPayload(), forKey: .pause)
        case .seek(let value):
            var nested = container.nestedContainer(keyedBy: SingleValueKeys.self, forKey: .seek)
            try nested.encode(value, forKey: ._0)
        case .stop:
            try container.encode(EmptyPayload(), forKey: .stop)
        case .status:
            try container.encode(EmptyPayload(), forKey: .status)
        }
    }

    private static let maxSubtitles = 16

    public var isValid: Bool {
        switch self {
        case .load(let url, let title, _, let subtitles), .enqueue(let url, let title, _, let subtitles):
            SafeURL.isNetworkMedia(url)
                && title.utf8.count <= 2048
                && subtitles.count <= Self.maxSubtitles
                && subtitles.allSatisfy(\.isValid)
        case .addView(let url, let title, _):
            SafeURL.isNetworkMedia(url) && title.utf8.count <= 2048
        case .seek(let value): value.isFinite && value >= 0 && value <= 31_536_000
        case .selectSubtitle(let index, _): index.map { (0..<Self.maxSubtitles).contains($0) } ?? true
        default: true
        }
    }
    public var description: String {
        switch self {
        case .load(let url, _, let isPrivate, _): "load(\(SafeURL.display(url))\(isPrivate ? ", private" : ""))"
        case .enqueue(let url, _, let isPrivate, _): "enqueue(\(SafeURL.display(url))\(isPrivate ? ", private" : ""))"
        case .addView(let url, _, let isPrivate): "addView(\(SafeURL.display(url))\(isPrivate ? ", private" : ""))"
        case .removeView(let id): "removeView(\(id))"
        case .focusAudio(let id): "focusAudio(\(id))"
        case .expandView(let id): "expandView(\(id))"
        case .retryView(let id): "retryView(\(id))"
        case .restoreGrid: "restoreGrid"
        case .exitMultiview: "exitMultiview"
        case .next: "next"
        case .retryCurrent: "retryCurrent"
        case .removeCurrent: "removeCurrent"
        case .playItem(let id): "playItem(\(id))"
        case .removeItem(let id): "removeItem(\(id))"
        case .selectSubtitle(let index, let itemID): "selectSubtitle(\(index.map(String.init) ?? "off"), \(itemID))"
        case .play: "play"
        case .pause: "pause"
        case .seek(let value): "seek(\(value))"
        case .stop: "stop"
        case .status: "status"
        }
    }
    public var debugDescription: String { description }
}
