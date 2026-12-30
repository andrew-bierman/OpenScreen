import Foundation

/// Playback destination protocol families supported or routed by OpenScreen.
public enum CastDestinationKind: String, CaseIterable, Equatable, Hashable, Sendable {
    case openScreenTV
    case airPlay
    case googleCast
    case webReceiver
    case dlna
    case roku
    case samsung

    public var displayName: String {
        switch self {
        case .openScreenTV: return "OpenScreen TV"
        case .airPlay: return "AirPlay"
        case .googleCast: return "Google Cast"
        case .webReceiver: return "Web Receiver"
        case .dlna: return "DLNA / UPnP"
        case .roku: return "Roku"
        case .samsung: return "Samsung TV"
        }
    }

    public var systemImage: String {
        switch self {
        case .openScreenTV: return "appletv.fill"
        case .airPlay: return "airplayvideo"
        case .googleCast: return "tv.badge.wifi"
        case .webReceiver: return "globe"
        case .dlna: return "dot.radiowaves.left.and.right"
        case .roku: return "tv"
        case .samsung: return "tv"
        }
    }

    public var supportsMultiview: Bool {
        self == .openScreenTV || self == .webReceiver
    }

    public var supportsSubtitles: Bool {
        switch self {
        case .openScreenTV, .airPlay, .googleCast, .webReceiver, .roku:
            return true
        case .dlna, .samsung:
            return false
        }
    }

    public var isCloudBacked: Bool {
        self == .googleCast
    }

    public var isUnencryptedLAN: Bool {
        self == .dlna || self == .roku
    }

    public func supports(mediaKind: MediaKind) -> Bool {
        switch self {
        case .openScreenTV, .airPlay:
            return ReceiverCapabilities.appleTV.supports(mediaKind) || mediaKind == .unknown
        case .googleCast, .webReceiver, .samsung:
            return mediaKind == .hls || mediaKind == .progressive || mediaKind == .dash || mediaKind == .unknown
        case .dlna:
            return mediaKind == .progressive || mediaKind == .hls || mediaKind == .unknown
        case .roku:
            return mediaKind == .hls || mediaKind == .progressive || mediaKind == .dash || mediaKind == .unknown
        }
    }

    var basePriority: Int {
        switch self {
        case .openScreenTV: return 100
        case .airPlay: return 85
        case .webReceiver: return 75
        case .googleCast: return 70
        case .samsung: return 60
        case .roku: return 55
        case .dlna: return 50
        }
    }
}

/// Concrete receiver destination evaluated by `CastDestinationRouter`.
public struct CastDestinationProfile: Identifiable, Equatable, Sendable {
    public let id: String
    public let name: String
    public let kind: CastDestinationKind
    public let isAvailable: Bool
    public let isPaired: Bool
    public let supportsEncryptedTransport: Bool

    public init(
        id: String,
        name: String,
        kind: CastDestinationKind,
        isAvailable: Bool = true,
        isPaired: Bool = false,
        supportsEncryptedTransport: Bool? = nil
    ) {
        self.id = id
        self.name = name
        self.kind = kind
        self.isAvailable = isAvailable
        self.isPaired = isPaired
        self.supportsEncryptedTransport = supportsEncryptedTransport ?? (!kind.isUnencryptedLAN)
    }

    /// Canonical fallback catalog of destination types when no custom LAN device list is provided.
    public static let defaultProfiles: [CastDestinationProfile] = [
        CastDestinationProfile(id: "default-openscreen-tv", name: "OpenScreen TV", kind: .openScreenTV, isPaired: true),
        CastDestinationProfile(id: "default-airplay", name: "AirPlay", kind: .airPlay),
        CastDestinationProfile(id: "default-web-receiver", name: "Web Receiver", kind: .webReceiver),
        CastDestinationProfile(id: "default-google-cast", name: "Google Cast", kind: .googleCast),
        CastDestinationProfile(id: "default-samsung", name: "Samsung TV", kind: .samsung),
        CastDestinationProfile(id: "default-roku", name: "Roku", kind: .roku),
        CastDestinationProfile(id: "default-dlna", name: "DLNA / UPnP", kind: .dlna)
    ]
}

/// Routing requirements and explicit privacy opt-in flags.
public struct CastRoutingPreferences: Equatable, Sendable {
    public let preferredKind: CastDestinationKind?
    public let requireMultiview: Bool
    public let requireSubtitles: Bool
    public let allowCloudCastForPrivate: Bool
    public let allowUnencryptedLANForPrivate: Bool

    public init(
        preferredKind: CastDestinationKind? = nil,
        requireMultiview: Bool = false,
        requireSubtitles: Bool = false,
        allowCloudCastForPrivate: Bool = false,
        allowUnencryptedLANForPrivate: Bool = false
    ) {
        self.preferredKind = preferredKind
        self.requireMultiview = requireMultiview
        self.requireSubtitles = requireSubtitles
        self.allowCloudCastForPrivate = allowCloudCastForPrivate
        self.allowUnencryptedLANForPrivate = allowUnencryptedLANForPrivate
    }
}

/// Ranked evaluation of one candidate destination with structured rationale and fallback warnings.
public struct CastDestinationRecommendation: Identifiable, Equatable, Sendable {
    public var id: String { destination.id }
    public let destination: CastDestinationProfile
    public let score: Int
    public let isEligible: Bool
    public let reasons: [String]
    public let warnings: [String]

    public init(
        destination: CastDestinationProfile,
        score: Int,
        isEligible: Bool,
        reasons: [String],
        warnings: [String]
    ) {
        self.destination = destination
        self.score = score
        self.isEligible = isEligible
        self.reasons = reasons
        self.warnings = warnings
    }
}

/// Deterministic routing output for a single `MediaCandidate`.
public struct CastRoutingDecision: Equatable, Sendable {
    public let recommended: CastDestinationRecommendation?
    public let ranked: [CastDestinationRecommendation]
    public let privacyIsolatedKinds: [CastDestinationKind]

    /// Concise user-facing hint suitable for inline stream badges.
    public var conciseSummary: String {
        guard let best = recommended else {
            return "No compatible receiver available"
        }
        if !privacyIsolatedKinds.isEmpty {
            return "Best private target: \(best.destination.name)"
        }
        return "Best target: \(best.destination.name)"
    }

    public init(
        recommended: CastDestinationRecommendation?,
        ranked: [CastDestinationRecommendation],
        privacyIsolatedKinds: [CastDestinationKind]
    ) {
        self.recommended = recommended
        self.ranked = ranked
        self.privacyIsolatedKinds = privacyIsolatedKinds
    }
}

/// Deterministic capability scorer and destination router ranking OpenScreen TV, AirPlay,
/// Google Cast, DLNA, Roku, Samsung, and Web Receiver destinations.
public enum CastDestinationRouter: Sendable {
    public static func route(
        candidate: MediaCandidate,
        destinations: [CastDestinationProfile] = CastDestinationProfile.defaultProfiles,
        preferences: CastRoutingPreferences = CastRoutingPreferences()
    ) -> CastRoutingDecision {
        var ranked: [CastDestinationRecommendation] = []
        ranked.reserveCapacity(destinations.count)
        var isolatedKinds: [CastDestinationKind] = []
        var seenIsolated: Set<CastDestinationKind> = []

        let hasSubtitles = !candidate.subtitles.isEmpty
        let isHTTPS = candidate.url.scheme?.lowercased() == "https"

        for profile in destinations {
            var score = profile.kind.basePriority
            var isEligible = true
            var reasons: [String] = []
            var warnings: [String] = []

            if !profile.isAvailable {
                isEligible = false
                warnings.append("\(profile.name) is currently unavailable.")
            }

            if !profile.kind.supports(mediaKind: candidate.kind) {
                isEligible = false
                warnings.append("\(profile.kind.displayName) does not support \(candidate.kind.rawValue.uppercased()) streams.")
            } else {
                reasons.append("Supports \(candidate.kind.rawValue.uppercased()) playback.")
            }

            // Strict privacy isolation for private-tab sources.
            if candidate.isPrivate {
                if profile.kind.isCloudBacked && !preferences.allowCloudCastForPrivate {
                    isEligible = false
                    warnings.append("Blocked for private sessions: \(profile.kind.displayName) routes through cloud receivers.")
                    if seenIsolated.insert(profile.kind).inserted {
                        isolatedKinds.append(profile.kind)
                    }
                } else if (profile.kind.isUnencryptedLAN || !profile.supportsEncryptedTransport)
                    && !preferences.allowUnencryptedLANForPrivate {
                    isEligible = false
                    warnings.append("Blocked for private sessions: \(profile.kind.displayName) uses unencrypted LAN transport.")
                    if seenIsolated.insert(profile.kind).inserted {
                        isolatedKinds.append(profile.kind)
                    }
                } else if profile.supportsEncryptedTransport {
                    score += 15
                    reasons.append("Preserves private-session transport isolation.")
                }
            }

            if preferences.requireMultiview {
                if profile.kind.supportsMultiview {
                    score += 25
                    reasons.append("Supports tiled Multiview.")
                } else {
                    isEligible = false
                    warnings.append("\(profile.kind.displayName) does not support Multiview.")
                }
            }

            if hasSubtitles || preferences.requireSubtitles {
                if profile.kind.supportsSubtitles {
                    score += 20
                    reasons.append("Supports external subtitle tracks.")
                } else if preferences.requireSubtitles {
                    isEligible = false
                    warnings.append("\(profile.kind.displayName) cannot render external subtitles.")
                } else {
                    score -= 15
                    warnings.append("External subtitles may not display on \(profile.kind.displayName).")
                }
            }

            if profile.kind == .dlna && candidate.kind == .hls {
                score -= 10
                warnings.append("Many DLNA renderers prefer progressive MP4 over adaptive HLS.")
            }

            if profile.kind == .openScreenTV && profile.isPaired {
                score += 15
                reasons.append("Authenticated TLS pairing ready.")
            } else if profile.isPaired {
                score += 8
                reasons.append("Already paired.")
            }

            if !isHTTPS && profile.kind == .googleCast {
                score -= 10
                warnings.append("Google Cast receivers generally require HTTPS media URLs.")
            }

            if preferences.preferredKind == profile.kind {
                score += 60
                reasons.append("Matches preferred destination.")
            }

            if !isEligible {
                score = min(score, -1)
            }

            ranked.append(
                CastDestinationRecommendation(
                    destination: profile,
                    score: score,
                    isEligible: isEligible,
                    reasons: reasons,
                    warnings: warnings
                )
            )
        }

        ranked.sort { lhs, rhs in
            if lhs.isEligible != rhs.isEligible { return lhs.isEligible && !rhs.isEligible }
            if lhs.score != rhs.score { return lhs.score > rhs.score }
            if lhs.destination.kind.basePriority != rhs.destination.kind.basePriority {
                return lhs.destination.kind.basePriority > rhs.destination.kind.basePriority
            }
            if lhs.destination.name != rhs.destination.name {
                return lhs.destination.name < rhs.destination.name
            }
            return lhs.destination.id < rhs.destination.id
        }

        let recommended = ranked.first(where: \.isEligible)
        return CastRoutingDecision(
            recommended: recommended,
            ranked: ranked,
            privacyIsolatedKinds: isolatedKinds
        )
    }
}
