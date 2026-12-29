import Foundation

/// Supported OpenScreen receiver target families.
public enum ReceiverFamily: String, Codable, Sendable, CaseIterable {
    case appleTV
    case googleCast
    case androidTV
    case webReceiver
}

/// Negotiated media and protocol capabilities for an OpenScreen receiver target.
public struct ReceiverCapabilities: Codable, Equatable, Sendable {
    public let family: ReceiverFamily
    public let formats: Set<MediaKind>
    public let browserCredentials: Bool
    public let directPlayback: Bool
    public let supportsMultiview: Bool
    public let supportsSubtitles: Bool
    public let supportsQueueRevision: Bool
    public let maxMultiviewTiles: Int
    public let protocolVersion: Int

    public init(
        family: ReceiverFamily = .appleTV,
        formats: Set<MediaKind>,
        browserCredentials: Bool,
        directPlayback: Bool,
        supportsMultiview: Bool = false,
        supportsSubtitles: Bool = true,
        supportsQueueRevision: Bool = false,
        maxMultiviewTiles: Int = 1,
        protocolVersion: Int = 2
    ) {
        self.family = family
        self.formats = formats
        self.browserCredentials = browserCredentials
        self.directPlayback = directPlayback
        self.supportsMultiview = supportsMultiview
        self.supportsSubtitles = supportsSubtitles
        self.supportsQueueRevision = supportsQueueRevision
        self.maxMultiviewTiles = supportsMultiview ? max(1, maxMultiviewTiles) : 1
        self.protocolVersion = protocolVersion
    }

    public func supports(_ kind: MediaKind) -> Bool {
        formats.contains(kind)
    }

    public static let appleTV = ReceiverCapabilities(
        family: .appleTV,
        formats: [.hls, .progressive],
        browserCredentials: false,
        directPlayback: true,
        supportsMultiview: true,
        supportsSubtitles: true,
        supportsQueueRevision: true,
        maxMultiviewTiles: 4,
        protocolVersion: 2
    )

    public static let googleCast = ReceiverCapabilities(
        family: .googleCast,
        formats: [.hls, .progressive, .dash],
        browserCredentials: false,
        directPlayback: true,
        supportsMultiview: false,
        supportsSubtitles: true,
        supportsQueueRevision: false,
        maxMultiviewTiles: 1,
        protocolVersion: 2
    )

    public static let androidTV = ReceiverCapabilities(
        family: .androidTV,
        formats: [.hls, .progressive, .dash],
        browserCredentials: false,
        directPlayback: true,
        supportsMultiview: true,
        supportsSubtitles: true,
        supportsQueueRevision: true,
        maxMultiviewTiles: 4,
        protocolVersion: 2
    )

    public static let webReceiver = ReceiverCapabilities(
        family: .webReceiver,
        formats: [.hls, .progressive],
        browserCredentials: false,
        directPlayback: true,
        supportsMultiview: true,
        supportsSubtitles: true,
        supportsQueueRevision: true,
        maxMultiviewTiles: 4,
        protocolVersion: 2
    )

    public static func forFamily(_ family: ReceiverFamily) -> ReceiverCapabilities {
        switch family {
        case .appleTV: .appleTV
        case .googleCast: .googleCast
        case .androidTV: .androidTV
        case .webReceiver: .webReceiver
        }
    }
}
