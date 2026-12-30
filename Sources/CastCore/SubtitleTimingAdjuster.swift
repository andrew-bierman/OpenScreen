import Foundation

/// Pre-indexed, chronologically sorted subtitle timeline supporting O(log N) binary-search
/// active cue lookups with optional timing sync offsets.
public struct SubtitleTimeline: Equatable, Sendable {
    public let cues: [SubtitleCue]
    /// Prefix maximum of `endSeconds` so overlapping cues are still discovered in O(log N).
    private let prefixMaxEnd: [Double]

    public var isEmpty: Bool { cues.isEmpty }
    public var count: Int { cues.count }

    public init(cues: [SubtitleCue]) {
        let sorted: [SubtitleCue]
        if Self.isSortedByStart(cues) {
            sorted = cues
        } else {
            sorted = cues.sorted { lhs, rhs in
                if lhs.startSeconds != rhs.startSeconds {
                    return lhs.startSeconds < rhs.startSeconds
                }
                return lhs.endSeconds < rhs.endSeconds
            }
        }
        self.cues = sorted
        var maxEnds: [Double] = []
        maxEnds.reserveCapacity(sorted.count)
        var runningMax = -Double.infinity
        for cue in sorted {
            if cue.endSeconds > runningMax {
                runningMax = cue.endSeconds
            }
            maxEnds.append(runningMax)
        }
        self.prefixMaxEnd = maxEnds
    }

    /// Finds all active cues at `playbackSeconds` adjusted by `offsetSeconds` in O(log N + k) time.
    /// Positive `offsetSeconds` delays subtitles (they appear later), so we query `playbackSeconds - offsetSeconds`.
    public func activeCues(at playbackSeconds: Double, offsetSeconds: TimeInterval = 0) -> [SubtitleCue] {
        guard playbackSeconds.isFinite, offsetSeconds.isFinite, !cues.isEmpty else { return [] }
        let queryTime = playbackSeconds - offsetSeconds

        // Binary search for the rightmost cue with `startSeconds <= queryTime`.
        var low = 0
        var high = cues.count
        while low < high {
            let mid = low + (high - low) / 2
            if cues[mid].startSeconds <= queryTime {
                low = mid + 1
            } else {
                high = mid
            }
        }
        let upper = low - 1
        guard upper >= 0 else { return [] }

        // Walk backward while `prefixMaxEnd[i] > queryTime` (stops immediately once no earlier cue can overlap).
        var matched: [SubtitleCue] = []
        var idx = upper
        while idx >= 0 && prefixMaxEnd[idx] > queryTime {
            let cue = cues[idx]
            if cue.startSeconds <= queryTime && queryTime < cue.endSeconds {
                matched.append(cue)
            }
            idx -= 1
        }
        if matched.count > 1 {
            matched.reverse()
        }
        return matched
    }

    /// Returns the combined active cue text at `playbackSeconds` adjusted by `offsetSeconds`.
    public func activeCueText(at playbackSeconds: Double, offsetSeconds: TimeInterval = 0) -> String? {
        let active = activeCues(at: playbackSeconds, offsetSeconds: offsetSeconds)
        guard !active.isEmpty else { return nil }
        if active.count == 1 { return active[0].text }
        return active.map(\.text).joined(separator: "\n")
    }

    private static func isSortedByStart(_ cues: [SubtitleCue]) -> Bool {
        guard cues.count > 1 else { return true }
        for idx in 1..<cues.count {
            if cues[idx - 1].startSeconds > cues[idx].startSeconds {
                return false
            }
        }
        return true
    }
}

/// Clamped subtitle timing sync controller (`-10.0...10.0` seconds) with configurable step increments,
/// non-negative shifted cue projection, and O(log N) shifted lookup.
public struct SubtitleTimingAdjuster: Equatable, Sendable {
    public static let minOffset: TimeInterval = -10.0
    public static let maxOffset: TimeInterval = 10.0
    public static let defaultStep: TimeInterval = 0.25

    public private(set) var offsetSeconds: TimeInterval
    public let stepSeconds: TimeInterval

    public init(offsetSeconds: TimeInterval = 0, stepSeconds: TimeInterval = defaultStep) {
        let safeStep = (stepSeconds.isFinite && stepSeconds > 0) ? stepSeconds : Self.defaultStep
        self.stepSeconds = safeStep
        self.offsetSeconds = Self.clamp(offsetSeconds)
    }

    public var isZero: Bool { abs(offsetSeconds) < 0.0005 }

    public var formattedOffset: String {
        if isZero { return "0.00s" }
        let sign = offsetSeconds > 0 ? "+" : "-"
        return String(format: "%@%.2fs", sign, abs(offsetSeconds))
    }

    /// Updates `offsetSeconds` clamped to `-10.0...10.0`.
    public mutating func setOffset(_ seconds: TimeInterval) {
        offsetSeconds = Self.clamp(seconds)
    }

    /// Nudges `offsetSeconds` by `steps * stepSeconds`, clamped to `-10.0...10.0`.
    public mutating func step(by steps: Int) {
        guard steps != 0 else { return }
        let next = offsetSeconds + Double(steps) * stepSeconds
        // Snap tiny floating-point residue around zero cleanly.
        let snapped = abs(next) < 0.0005 ? 0 : (next * 1000.0).rounded() / 1000.0
        offsetSeconds = Self.clamp(snapped)
    }

    /// Resets `offsetSeconds` back to `0`.
    public mutating func reset() {
        offsetSeconds = 0
    }

    /// Projects a single cue by `offsetSeconds`, clamping negative timestamps cleanly to `0`
    /// and dropping cues shifted completely before `0`.
    public func shiftedCue(_ cue: SubtitleCue) -> SubtitleCue? {
        let shiftedEnd = cue.endSeconds + offsetSeconds
        guard shiftedEnd > 0 else { return nil }
        let shiftedStart = max(0, cue.startSeconds + offsetSeconds)
        guard shiftedEnd > shiftedStart else { return nil }
        return SubtitleCue(startSeconds: shiftedStart, endSeconds: shiftedEnd, text: cue.text)
    }

    /// Projects all cues by `offsetSeconds`, dropping any that end at or before `0`.
    public func shiftedCues(_ cues: [SubtitleCue]) -> [SubtitleCue] {
        guard !isZero else { return cues }
        var result: [SubtitleCue] = []
        result.reserveCapacity(cues.count)
        for cue in cues {
            if let shifted = shiftedCue(cue) {
                result.append(shifted)
            }
        }
        return result
    }

    /// Performs an O(log N) shifted active cue lookup against a pre-indexed `SubtitleTimeline`.
    public func activeCueText(at playbackSeconds: Double, in timeline: SubtitleTimeline) -> String? {
        guard playbackSeconds.isFinite, playbackSeconds >= 0 else { return nil }
        return timeline.activeCueText(at: playbackSeconds, offsetSeconds: offsetSeconds)
    }

    /// Performs a shifted active cue lookup against raw `[SubtitleCue]`.
    public func activeCueText(at playbackSeconds: Double, in cues: [SubtitleCue]) -> String? {
        guard playbackSeconds.isFinite, playbackSeconds >= 0, !cues.isEmpty else { return nil }
        return SubtitleTimeline(cues: cues).activeCueText(at: playbackSeconds, offsetSeconds: offsetSeconds)
    }

    public static func clamp(_ seconds: TimeInterval) -> TimeInterval {
        guard seconds.isFinite else { return 0 }
        return min(max(seconds, minOffset), maxOffset)
    }
}
