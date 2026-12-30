import Foundation

/// HLS media playlist type (`#EXT-X-PLAYLIST-TYPE`).
public enum HLSPlaylistType: String, Equatable, Sendable {
    case live
    case event
    case vod
}

/// Parsed sliding-window DVR model for an HLS media playlist (`#EXT-X-TARGETDURATION`,
/// `#EXT-X-MEDIA-SEQUENCE`, `#EXT-X-PROGRAM-DATE-TIME`, `#EXT-X-PART-INF`, `#EXT-X-PART`,
/// `#EXT-X-PLAYLIST-TYPE`, `#EXT-X-ENDLIST`, `#EXTINF`).
public struct LiveDVRWindow: Equatable, Sendable {
    public let playlistType: HLSPlaylistType
    public let isEnded: Bool
    public let targetDuration: TimeInterval
    public let mediaSequence: Int
    public let segmentCount: Int
    public let partialSegmentCount: Int
    public let partTargetDuration: TimeInterval?
    public let programDateTime: Date?
    public let windowStart: TimeInterval
    public let windowEnd: TimeInterval
    public let evictionMargin: TimeInterval
    public let liveEdgeHoldBack: TimeInterval

    public var duration: TimeInterval { max(0, windowEnd - windowStart) }
    public var isLive: Bool { !isEnded && playlistType != .vod }
    public var isLowLatency: Bool { partialSegmentCount > 0 || (partTargetDuration ?? 0) > 0 }

    /// Earliest safe seekable position accounting for live eviction margin.
    public var safeSeekStart: TimeInterval {
        guard isLive else { return windowStart }
        return min(windowEnd, windowStart + evictionMargin)
    }

    /// Latest safe seekable live edge accounting for hold-back buffer.
    public var safeLiveEdge: TimeInterval {
        guard isLive else { return windowEnd }
        return max(safeSeekStart, windowEnd - liveEdgeHoldBack)
    }

    public var seekableRange: ClosedRange<TimeInterval> {
        safeSeekStart...max(safeSeekStart, safeLiveEdge)
    }

    public var supportsDVR: Bool {
        seekableRange.upperBound > seekableRange.lowerBound
    }

    /// Clamps `position` into the safe seekable DVR range, returning `nil` for non-finite inputs.
    public func clampSeek(_ position: TimeInterval) -> TimeInterval? {
        guard position.isFinite else { return nil }
        let range = seekableRange
        return min(max(position, range.lowerBound), range.upperBound)
    }

    /// Distance in seconds behind the safe live edge (`0` when at or ahead of the live edge).
    public func liveEdgeDistance(from position: TimeInterval) -> TimeInterval? {
        guard position.isFinite else { return nil }
        return max(0, safeLiveEdge - position)
    }

    /// Returns `true` when `position` is within `threshold` seconds of the live edge.
    public func isAtLiveEdge(position: TimeInterval, threshold: TimeInterval? = nil) -> Bool {
        guard let distance = liveEdgeDistance(from: position) else { return false }
        let limit: TimeInterval
        if let threshold, threshold.isFinite, threshold >= 0 {
            limit = threshold
        } else {
            limit = max(2.0, min(15.0, targetDuration * 2.0))
        }
        return distance <= limit
    }

    /// Estimates end-to-end live latency in seconds using `#EXT-X-PROGRAM-DATE-TIME` wall-clock
    /// alignment when available, falling back to playlist hold-back + distance from live edge.
    public func estimatedLiveLatency(at position: TimeInterval, now: Date = Date()) -> TimeInterval? {
        guard isLive, position.isFinite else { return nil }
        if let pdt = programDateTime {
            let offsetFromStart = max(0, position - windowStart)
            let playbackWallClock = pdt.addingTimeInterval(offsetFromStart)
            let latency = now.timeIntervalSince(playbackWallClock)
            if latency.isFinite && latency >= 0 {
                return latency
            }
        }
        let distance = max(0, windowEnd - position)
        return max(liveEdgeHoldBack, distance)
    }

    /// Bridges into `LiveSeekWindow` for existing player controls.
    public func toLiveSeekWindow(liveEdgeTolerance: TimeInterval? = nil) -> LiveSeekWindow? {
        let tolerance = liveEdgeTolerance ?? max(2.0, min(15.0, targetDuration * 2.0))
        return LiveSeekWindow(start: safeSeekStart, end: safeLiveEdge, liveEdgeTolerance: tolerance)
    }

    /// Formats a live latency or behind-live distance for HUD labels (e.g. `"-12s"` or `"Live"`).
    public static func formatBehindLive(_ seconds: TimeInterval) -> String {
        guard seconds.isFinite, seconds >= 1 else { return "Live" }
        let rounded = Int(seconds.rounded())
        if rounded >= 3600 {
            let h = rounded / 3600
            let m = (rounded % 3600) / 60
            return "-\(h)h \(m)m"
        }
        if rounded >= 60 {
            let m = rounded / 60
            let s = rounded % 60
            return String(format: "-%d:%02d", m, s)
        }
        return "-\(rounded)s"
    }

    /// Single-pass HLS media playlist parser producing a `LiveDVRWindow`.
    public static func parse(playlist: String, windowStart: TimeInterval = 0) -> LiveDVRWindow? {
        guard !playlist.isEmpty, windowStart.isFinite, windowStart >= 0 else { return nil }

        var sawM3U = false
        var playlistType: HLSPlaylistType = .live
        var isEnded = false
        var targetDuration: TimeInterval = 0
        var mediaSequence = 0
        var segmentCount = 0
        var partialSegmentCount = 0
        var partTargetDuration: TimeInterval?
        var firstProgramDateTime: Date?
        var totalDuration: TimeInterval = 0
        var pendingPartDuration: TimeInterval = 0
        var explicitHoldBack: TimeInterval?
        var explicitPartHoldBack: TimeInterval?

        playlist.enumerateLines { rawLine, _ in
            let line = rawLine.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !line.isEmpty else { return }

            if !sawM3U {
                if line == "#EXTM3U" { sawM3U = true }
                return
            }

            if line.hasPrefix("#EXTINF:") {
                let valuePart = line.dropFirst(8)
                let durationToken = valuePart.split(separator: ",", maxSplits: 1, omittingEmptySubsequences: false).first ?? valuePart
                if let dur = Double(durationToken.trimmingCharacters(in: .whitespaces)), dur.isFinite, dur > 0 {
                    totalDuration += dur
                    segmentCount += 1
                    // Completed full segment supersedes trailing partial durations for that segment.
                    pendingPartDuration = 0
                }
            } else if line.hasPrefix("#EXT-X-TARGETDURATION:") {
                if let val = Double(line.dropFirst(22).trimmingCharacters(in: .whitespaces)), val.isFinite, val > 0 {
                    targetDuration = val
                }
            } else if line.hasPrefix("#EXT-X-MEDIA-SEQUENCE:") {
                if let seq = Int(line.dropFirst(22).trimmingCharacters(in: .whitespaces)), seq >= 0 {
                    mediaSequence = seq
                }
            } else if line.hasPrefix("#EXT-X-PLAYLIST-TYPE:") {
                let rawType = line.dropFirst(21).trimmingCharacters(in: .whitespaces).uppercased()
                switch rawType {
                case "VOD": playlistType = .vod
                case "EVENT": playlistType = .event
                default: playlistType = .live
                }
            } else if line == "#EXT-X-ENDLIST" {
                isEnded = true
            } else if line.hasPrefix("#EXT-X-PROGRAM-DATE-TIME:") {
                if firstProgramDateTime == nil {
                    let rawDate = String(line.dropFirst(25).trimmingCharacters(in: .whitespaces))
                    firstProgramDateTime = parseISO8601(rawDate)
                }
            } else if line.hasPrefix("#EXT-X-PART-INF:") {
                if let partTarget = parseAttributeDouble(named: "PART-TARGET", in: line.dropFirst(16)), partTarget > 0 {
                    partTargetDuration = partTarget
                }
            } else if line.hasPrefix("#EXT-X-PART:") {
                if let dur = parseAttributeDouble(named: "DURATION", in: line.dropFirst(12)), dur > 0 {
                    partialSegmentCount += 1
                    pendingPartDuration += dur
                }
            } else if line.hasPrefix("#EXT-X-SERVER-CONTROL:") {
                let attrs = line.dropFirst(22)
                if let hb = parseAttributeDouble(named: "HOLD-BACK", in: attrs), hb > 0 {
                    explicitHoldBack = hb
                }
                if let phb = parseAttributeDouble(named: "PART-HOLD-BACK", in: attrs), phb > 0 {
                    explicitPartHoldBack = phb
                }
            }
        }

        let effectiveDuration = totalDuration + pendingPartDuration
        guard sawM3U, (segmentCount > 0 || partialSegmentCount > 0), effectiveDuration > 0 else {
            return nil
        }

        let effectiveTarget = targetDuration > 0
            ? targetDuration
            : max(1.0, effectiveDuration / Double(max(1, segmentCount)))
        let isLive = !isEnded && playlistType != .vod
        let isLLHLS = partialSegmentCount > 0 || (partTargetDuration ?? 0) > 0

        let holdBack: TimeInterval
        if !isLive {
            holdBack = 0
        } else if isLLHLS {
            holdBack = explicitPartHoldBack ?? ((partTargetDuration ?? min(1.0, effectiveTarget / 3.0)) * 3.0)
        } else {
            holdBack = explicitHoldBack ?? (effectiveTarget * 3.0)
        }

        // Keep at least one target segment inside the left edge of a sliding live playlist so seeks don't 404.
        let evictionMargin: TimeInterval
        if isLive && playlistType == .live {
            evictionMargin = min(effectiveTarget, effectiveDuration * 0.25)
        } else {
            evictionMargin = 0
        }

        return LiveDVRWindow(
            playlistType: playlistType,
            isEnded: isEnded,
            targetDuration: effectiveTarget,
            mediaSequence: mediaSequence,
            segmentCount: segmentCount,
            partialSegmentCount: partialSegmentCount,
            partTargetDuration: partTargetDuration,
            programDateTime: firstProgramDateTime,
            windowStart: windowStart,
            windowEnd: windowStart + effectiveDuration,
            evictionMargin: evictionMargin,
            liveEdgeHoldBack: min(holdBack, effectiveDuration)
        )
    }

    private static func parseAttributeDouble(named key: String, in attrs: Substring) -> Double? {
        let prefix = key + "="
        for token in attrs.split(separator: ",") {
            let trimmed = token.trimmingCharacters(in: .whitespaces)
            if trimmed.hasPrefix(prefix) {
                let raw = trimmed.dropFirst(prefix.count).trimmingCharacters(in: CharacterSet(charactersIn: "\" "))
                if let val = Double(raw), val.isFinite {
                    return val
                }
            }
        }
        return nil
    }

    private static func parseISO8601(_ raw: String) -> Date? {
        let withFrac = ISO8601DateFormatter()
        withFrac.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        if let date = withFrac.date(from: raw) {
            return date
        }
        let basic = ISO8601DateFormatter()
        basic.formatOptions = [.withInternetDateTime]
        return basic.date(from: raw)
    }
}
