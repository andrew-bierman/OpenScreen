import Foundation

/// Thresholds controlling playback health classification and ABR oscillation detection.
public struct ABRHealthConfig: Equatable, Sendable {
    public let oscillationWindowSeconds: TimeInterval
    public let oscillationThreshold: Int
    public let degradedRebufferRatio: Double
    public let unstableRebufferRatio: Double
    public let slowStartupMilliseconds: Double
    public let degradedStallCount: Int
    public let unstableStallCount: Int

    public init(
        oscillationWindowSeconds: TimeInterval = 60,
        oscillationThreshold: Int = 3,
        degradedRebufferRatio: Double = 0.03,
        unstableRebufferRatio: Double = 0.10,
        slowStartupMilliseconds: Double = 3_000,
        degradedStallCount: Int = 2,
        unstableStallCount: Int = 4
    ) {
        self.oscillationWindowSeconds = max(1, oscillationWindowSeconds)
        self.oscillationThreshold = max(2, oscillationThreshold)
        self.degradedRebufferRatio = max(0, degradedRebufferRatio)
        self.unstableRebufferRatio = max(self.degradedRebufferRatio, unstableRebufferRatio)
        self.slowStartupMilliseconds = max(0, slowStartupMilliseconds)
        self.degradedStallCount = max(1, degradedStallCount)
        self.unstableStallCount = max(self.degradedStallCount, unstableStallCount)
    }

    public static let `default` = ABRHealthConfig()
}

/// Overall stream health grade derived from buffering, startup latency, and ABR stability.
public enum PlaybackHealthStatus: String, Codable, Equatable, Sendable {
    case healthy
    case degraded
    case unstable

    public var displayName: String {
        switch self {
        case .healthy: "Healthy"
        case .degraded: "Degraded"
        case .unstable: "Unstable"
        }
    }

    public var symbolName: String {
        switch self {
        case .healthy: "checkmark.seal.fill"
        case .degraded: "exclamationmark.triangle.fill"
        case .unstable: "xmark.octagon.fill"
        }
    }
}

/// Conservative resolution or bandwidth cap recommendation clamped to available HLS variants.
public struct ABRRecommendation: Equatable, Sendable {
    public let suggestedPreference: HLSQualityPreference
    public let targetVariant: HLSVariant
    public let reason: String

    public init(
        suggestedPreference: HLSQualityPreference,
        targetVariant: HLSVariant,
        reason: String
    ) {
        self.suggestedPreference = suggestedPreference
        self.targetVariant = targetVariant
        self.reason = reason
    }
}

/// Aggregated playback health metrics and optional ABR cap recommendation.
public struct ABRHealthReport: Equatable, Sendable {
    public let status: PlaybackHealthStatus
    public let startupLatencyMs: Double?
    public let stallCount: Int
    public let totalStallDurationMs: Double
    public let rebufferRatio: Double
    public let stallFrequencyPerMinute: Double
    public let variantSwitchCount: Int
    public let recentOscillationSwitches: Int
    public let isOscillating: Bool
    public let httpRecoveryAttempts: Int
    public let httpRecoverySuccesses: Int
    public let averageSeekLatencyMs: Double?
    public let recommendation: ABRRecommendation?

    public init(
        status: PlaybackHealthStatus,
        startupLatencyMs: Double?,
        stallCount: Int,
        totalStallDurationMs: Double,
        rebufferRatio: Double,
        stallFrequencyPerMinute: Double,
        variantSwitchCount: Int,
        recentOscillationSwitches: Int,
        isOscillating: Bool,
        httpRecoveryAttempts: Int,
        httpRecoverySuccesses: Int,
        averageSeekLatencyMs: Double?,
        recommendation: ABRRecommendation?
    ) {
        self.status = status
        self.startupLatencyMs = startupLatencyMs
        self.stallCount = stallCount
        self.totalStallDurationMs = totalStallDurationMs
        self.rebufferRatio = rebufferRatio
        self.stallFrequencyPerMinute = stallFrequencyPerMinute
        self.variantSwitchCount = variantSwitchCount
        self.recentOscillationSwitches = recentOscillationSwitches
        self.isOscillating = isOscillating
        self.httpRecoveryAttempts = httpRecoveryAttempts
        self.httpRecoverySuccesses = httpRecoverySuccesses
        self.averageSeekLatencyMs = averageSeekLatencyMs
        self.recommendation = recommendation
    }
}

/// Analyzes buffered `PlaybackDiagnosticEvent` streams for buffering health, ABR thrashing,
/// and conservative quality-cap recommendations clamped to the available `HLSVariant` ladder.
public enum ABRHealthAnalyzer: Sendable {
    public static func analyze(
        events: [PlaybackDiagnosticEvent],
        sessionDurationSeconds: TimeInterval,
        availableVariants: [HLSVariant] = [],
        currentPreference: HLSQualityPreference = .auto,
        config: ABRHealthConfig = .default,
        now: Date? = nil
    ) -> ABRHealthReport {
        var startupLatencyMs: Double?
        var stallStartCount = 0
        var stallEndCount = 0
        var totalStallDurationMs: Double = 0
        var variantSwitchCount = 0
        var switchTimestamps: [Date] = []
        var seekTotalMs: Double = 0
        var seekCount = 0
        var httpRecoveryAttempts = 0
        var httpRecoverySuccesses = 0
        var openStallStart: Date?

        let referenceNow = now ?? events.last?.timestamp ?? Date()

        for event in events {
            switch event.kind {
            case .startupLatency(let ms):
                if ms.isFinite, ms >= 0 {
                    startupLatencyMs = ms
                }
            case .stallStart:
                stallStartCount += 1
                if openStallStart == nil {
                    openStallStart = event.timestamp
                }
            case .stallEnd(let durationMs):
                stallEndCount += 1
                if durationMs.isFinite, durationMs >= 0 {
                    totalStallDurationMs += durationMs
                }
                openStallStart = nil
            case .variantSwitch:
                variantSwitchCount += 1
                switchTimestamps.append(event.timestamp)
            case .seekLatency(let ms):
                if ms.isFinite, ms >= 0 {
                    seekTotalMs += ms
                    seekCount += 1
                }
            case .httpRecovery(_, let succeeded):
                httpRecoveryAttempts += 1
                if succeeded {
                    httpRecoverySuccesses += 1
                }
            }
        }

        if let openStallStart {
            let ongoingMs = max(0, referenceNow.timeIntervalSince(openStallStart) * 1000.0)
            if ongoingMs.isFinite {
                totalStallDurationMs += ongoingMs
            }
        }

        let stallCount = max(stallStartCount, stallEndCount)
        let totalStallSeconds = totalStallDurationMs / 1000.0
        let safeSessionSeconds = (sessionDurationSeconds.isFinite && sessionDurationSeconds > 0) ? sessionDurationSeconds : 0
        let denominatorSeconds = max(safeSessionSeconds, totalStallSeconds)
        let rebufferRatio: Double = denominatorSeconds > 0
            ? min(1.0, max(0.0, totalStallSeconds / denominatorSeconds))
            : 0.0

        let stallFrequencyPerMinute: Double = safeSessionSeconds > 0
            ? Double(stallCount) / (safeSessionSeconds / 60.0)
            : 0.0

        let windowStart = referenceNow.addingTimeInterval(-config.oscillationWindowSeconds)
        var recentSwitches = 0
        for ts in switchTimestamps where ts >= windowStart && ts <= referenceNow {
            recentSwitches += 1
        }
        let isOscillating = recentSwitches >= config.oscillationThreshold

        let status: PlaybackHealthStatus
        if rebufferRatio >= config.unstableRebufferRatio
            || stallCount >= config.unstableStallCount
            || (isOscillating && stallCount >= 1) {
            status = .unstable
        } else if rebufferRatio >= config.degradedRebufferRatio
            || stallCount >= config.degradedStallCount
            || isOscillating
            || (startupLatencyMs ?? 0) >= config.slowStartupMilliseconds {
            status = .degraded
        } else {
            status = .healthy
        }

        let averageSeekLatencyMs: Double? = seekCount > 0 ? (seekTotalMs / Double(seekCount)) : nil

        let recommendation = makeRecommendation(
            status: status,
            isOscillating: isOscillating,
            rebufferRatio: rebufferRatio,
            stallCount: stallCount,
            availableVariants: availableVariants,
            currentPreference: currentPreference
        )

        return ABRHealthReport(
            status: status,
            startupLatencyMs: startupLatencyMs,
            stallCount: stallCount,
            totalStallDurationMs: totalStallDurationMs,
            rebufferRatio: rebufferRatio,
            stallFrequencyPerMinute: stallFrequencyPerMinute,
            variantSwitchCount: variantSwitchCount,
            recentOscillationSwitches: recentSwitches,
            isOscillating: isOscillating,
            httpRecoveryAttempts: httpRecoveryAttempts,
            httpRecoverySuccesses: httpRecoverySuccesses,
            averageSeekLatencyMs: averageSeekLatencyMs,
            recommendation: recommendation
        )
    }

    private static func makeRecommendation(
        status: PlaybackHealthStatus,
        isOscillating: Bool,
        rebufferRatio: Double,
        stallCount: Int,
        availableVariants: [HLSVariant],
        currentPreference: HLSQualityPreference
    ) -> ABRRecommendation? {
        guard status != .healthy else { return nil }
        let ordered = PlaybackQualityPolicy.orderedVariants(availableVariants)
        guard ordered.count >= 2 else { return nil }

        let currentIndex: Int
        if let selected = PlaybackQualityPolicy.selectVariant(from: ordered, preference: currentPreference),
           let idx = ordered.firstIndex(of: selected.variant) {
            currentIndex = idx
        } else {
            currentIndex = 0
        }

        let stepDown = status == .unstable ? 2 : 1
        let targetIndex = min(ordered.count - 1, currentIndex + stepDown)
        guard targetIndex > currentIndex else {
            // Already at the lowest available rung.
            return nil
        }

        let target = ordered[targetIndex]
        let suggestedPreference: HLSQualityPreference
        let rungLabel: String
        if let height = target.height, height > 0 {
            suggestedPreference = .maxHeight(height)
            rungLabel = "\(height)p"
        } else if let bandwidth = target.bandwidth, bandwidth > 0 {
            suggestedPreference = .maxBandwidth(bandwidth)
            rungLabel = "\(max(1, bandwidth / 1000)) kbps"
        } else {
            suggestedPreference = .exact(variantID: target.id)
            rungLabel = "lower bitrate rung"
        }

        let trigger: String
        if isOscillating {
            trigger = "Frequent quality switches detected"
        } else if rebufferRatio >= 0.10 || stallCount >= 4 {
            trigger = "High rebuffering (\(Int((rebufferRatio * 100).rounded()))%)"
        } else {
            trigger = "Elevated buffering (\(stallCount) \(stallCount == 1 ? "stall" : "stalls"))"
        }

        return ABRRecommendation(
            suggestedPreference: suggestedPreference,
            targetVariant: target,
            reason: "\(trigger); capping to \(rungLabel) can stabilize playback."
        )
    }
}
