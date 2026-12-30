import Foundation

public enum HLSQualityPreference: Equatable, Hashable, Sendable {
    case auto
    case highest
    case maxHeight(Int)
    case maxBandwidth(Int)
    case exact(variantID: String)
}

public struct HLSQualitySelection: Equatable, Sendable {
    public let variant: HLSVariant
    public let preference: HLSQualityPreference
    public let isFallback: Bool

    public init(variant: HLSVariant, preference: HLSQualityPreference, isFallback: Bool) {
        self.variant = variant
        self.preference = preference
        self.isFallback = isFallback
    }

    public var label: String {
        if let height = variant.height, height > 0 {
            return "\(height)p"
        }
        if let bandwidth = variant.bandwidth, bandwidth > 0 {
            return "\(max(1, bandwidth / 1000)) kbps"
        }
        return "Adaptive HLS"
    }

    public var safeSourceDescription: String {
        SafeURL.display(variant.url)
    }
}

public enum PlaybackQualityPolicy: Sendable {
    public static func orderedVariants(_ variants: [HLSVariant]) -> [HLSVariant] {
        guard !variants.isEmpty else { return [] }
        if variants.count == 1 {
            return SafeURL.isNetworkMedia(variants[0].url) ? variants : []
        }
        var seen: Set<String> = []
        seen.reserveCapacity(variants.count)
        var filtered: [HLSVariant] = []
        filtered.reserveCapacity(variants.count)
        var isAlreadySorted = true
        var previous: HLSVariant?
        for variant in variants {
            guard SafeURL.isNetworkMedia(variant.url), seen.insert(variant.id).inserted else { continue }
            if let previous, !isStrictlyBefore(previous, variant) {
                isAlreadySorted = false
            }
            filtered.append(variant)
            previous = variant
        }
        return isAlreadySorted ? filtered : filtered.sorted(by: isStrictlyBefore)
    }

    private static func isStrictlyBefore(_ lhs: HLSVariant, _ rhs: HLSVariant) -> Bool {
        let lhsHeight = normalizedMetric(lhs.height)
        let rhsHeight = normalizedMetric(rhs.height)
        if lhsHeight != rhsHeight {
            return lhsHeight > rhsHeight
        }
        let lhsBandwidth = normalizedMetric(lhs.bandwidth)
        let rhsBandwidth = normalizedMetric(rhs.bandwidth)
        if lhsBandwidth != rhsBandwidth {
            return lhsBandwidth > rhsBandwidth
        }
        return lhs.id < rhs.id
    }

    public static func selectVariant(from variants: [HLSVariant], preference: HLSQualityPreference) -> HLSQualitySelection? {
        let ordered = orderedVariants(variants)
        guard let highest = ordered.first, let lowest = ordered.last else {
            return nil
        }

        switch preference {
        case .auto, .highest:
            return HLSQualitySelection(variant: highest, preference: preference, isFallback: false)

        case .maxHeight(let cap):
            guard cap > 0 else { return nil }
            if let match = ordered.first(where: { variant in
                guard let height = variant.height, height > 0 else { return false }
                return height <= cap
            }) {
                return HLSQualitySelection(variant: match, preference: preference, isFallback: false)
            }
            let fallback = ordered.last(where: { ($0.height ?? 0) > 0 }) ?? lowest
            return HLSQualitySelection(variant: fallback, preference: preference, isFallback: true)

        case .maxBandwidth(let cap):
            guard cap > 0 else { return nil }
            if let match = ordered.first(where: { variant in
                guard let bandwidth = variant.bandwidth, bandwidth > 0 else { return false }
                return bandwidth <= cap
            }) {
                return HLSQualitySelection(variant: match, preference: preference, isFallback: false)
            }
            var fallback: HLSVariant?
            for variant in ordered {
                guard let bandwidth = variant.bandwidth, bandwidth > 0 else { continue }
                if let current = fallback, let currentBandwidth = current.bandwidth, bandwidth >= currentBandwidth {
                    continue
                }
                fallback = variant
            }
            return HLSQualitySelection(variant: fallback ?? lowest, preference: preference, isFallback: true)

        case .exact(let variantID):
            if let match = ordered.first(where: { $0.id == variantID }) {
                return HLSQualitySelection(variant: match, preference: preference, isFallback: false)
            }
            return HLSQualitySelection(variant: highest, preference: preference, isFallback: true)
        }
    }

    private static func normalizedMetric(_ value: Int?) -> Int {
        guard let value, value > 0 else { return 0 }
        return value
    }
}

public struct LiveSeekWindow: Equatable, Sendable {
    public let start: TimeInterval
    public let end: TimeInterval
    public let liveEdgeTolerance: TimeInterval

    public init?(start: TimeInterval, end: TimeInterval, liveEdgeTolerance: TimeInterval = 15) {
        guard start.isFinite, end.isFinite, liveEdgeTolerance.isFinite,
              start >= 0, end >= start, liveEdgeTolerance >= 0 else {
            return nil
        }
        self.start = start
        self.end = end
        self.liveEdgeTolerance = liveEdgeTolerance
    }

    public var duration: TimeInterval { end - start }
    public var supportsDVR: Bool { duration > 0 }
    public var liveEdgeTarget: TimeInterval { end }

    public func clamp(_ target: TimeInterval) -> TimeInterval? {
        guard target.isFinite else { return nil }
        return min(max(target, start), end)
    }

    public func isAtLiveEdge(_ position: TimeInterval) -> Bool {
        guard position.isFinite, position >= start else { return false }
        let threshold = max(start, end - liveEdgeTolerance)
        return position >= threshold
    }

    public func distanceFromLiveEdge(_ position: TimeInterval) -> TimeInterval? {
        guard let clamped = clamp(position) else { return nil }
        return max(0, end - clamped)
    }
}

public enum SourceFreshnessState: Equatable, Sendable {
    case fresh(remaining: TimeInterval?)
    case expiringSoon(remaining: TimeInterval)
    case expired(expiredFor: TimeInterval)

    public var isUsable: Bool {
        switch self {
        case .fresh, .expiringSoon:
            return true
        case .expired:
            return false
        }
    }

    public var needsRediscovery: Bool {
        switch self {
        case .fresh:
            return false
        case .expiringSoon, .expired:
            return true
        }
    }
}

public struct SourceFreshnessReport: Equatable, Sendable {
    public let safeSourceDescription: String
    public let state: SourceFreshnessState
    public let evaluatedAt: Date
    public let expiresAt: Date?

    public init(safeSourceDescription: String, state: SourceFreshnessState, evaluatedAt: Date, expiresAt: Date?) {
        self.safeSourceDescription = safeSourceDescription
        self.state = state
        self.evaluatedAt = evaluatedAt
        self.expiresAt = expiresAt
    }

    public var summary: String {
        switch state {
        case .fresh:
            return "\(safeSourceDescription) source is fresh"
        case .expiringSoon:
            return "\(safeSourceDescription) source is expiring soon"
        case .expired:
            return "\(safeSourceDescription) source expired; rediscover source"
        }
    }
}

public struct SourceFreshnessPolicy: Equatable, Sendable {
    public let maxAge: TimeInterval?
    public let warningWindow: TimeInterval

    public init?(maxAge: TimeInterval? = nil, warningWindow: TimeInterval = 60) {
        if let maxAge {
            guard maxAge.isFinite, maxAge > 0 else { return nil }
        }
        guard warningWindow.isFinite, warningWindow >= 0 else { return nil }
        self.maxAge = maxAge
        self.warningWindow = warningWindow
    }

    public func evaluate(url: URL, discoveredAt: Date, expiresAt: Date? = nil, now: Date = Date()) -> SourceFreshnessReport {
        let safeSource = SafeURL.display(url)
        let effectiveExpiry: Date?
        switch (expiresAt, maxAge) {
        case (let explicit?, let ttl?):
            effectiveExpiry = min(explicit, discoveredAt.addingTimeInterval(ttl))
        case (let explicit?, nil):
            effectiveExpiry = explicit
        case (nil, let ttl?):
            effectiveExpiry = discoveredAt.addingTimeInterval(ttl)
        case (nil, nil):
            effectiveExpiry = nil
        }

        guard let deadline = effectiveExpiry else {
            return SourceFreshnessReport(
                safeSourceDescription: safeSource,
                state: .fresh(remaining: nil),
                evaluatedAt: now,
                expiresAt: nil
            )
        }

        let remaining = deadline.timeIntervalSince(now)
        let state: SourceFreshnessState
        if remaining <= 0 {
            state = .expired(expiredFor: -remaining)
        } else if remaining <= warningWindow {
            state = .expiringSoon(remaining: remaining)
        } else {
            state = .fresh(remaining: remaining)
        }

        return SourceFreshnessReport(
            safeSourceDescription: safeSource,
            state: state,
            evaluatedAt: now,
            expiresAt: deadline
        )
    }

    public func evaluate(candidate: MediaCandidate, discoveredAt: Date, expiresAt: Date? = nil, now: Date = Date()) -> SourceFreshnessReport {
        evaluate(url: candidate.url, discoveredAt: discoveredAt, expiresAt: expiresAt, now: now)
    }
}
