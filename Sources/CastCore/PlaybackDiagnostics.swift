import Foundation

/// Privacy-safe scrubbed representation of a playback URL.
/// Strips userinfo/credentials, query parameters, fragments, and sensitive path segments,
/// and unconditionally redacts private-browsing sources to `"<private-session>"`.
public struct RedactedURL: Codable, Equatable, Hashable, Sendable, CustomStringConvertible, CustomDebugStringConvertible {
    public static let privatePlaceholder = "<private-session>"
    public static let unknownPlaceholder = "<unknown>"

    public let value: String
    public let isPrivate: Bool

    public var description: String { value }
    public var debugDescription: String { value }

    public init(value: String, isPrivate: Bool) {
        self.value = value
        self.isPrivate = isPrivate
    }

    /// Scrubs `url` into a privacy-safe diagnostic label.
    public static func redact(_ url: URL?, isPrivate: Bool = false) -> RedactedURL {
        if isPrivate {
            return RedactedURL(value: privatePlaceholder, isPrivate: true)
        }
        guard let url else {
            return RedactedURL(value: unknownPlaceholder, isPrivate: false)
        }
        return redactComponents(from: url)
    }

    /// Scrubs a raw URL string into a privacy-safe diagnostic label.
    public static func redact(urlString: String?, isPrivate: Bool = false) -> RedactedURL {
        if isPrivate {
            return RedactedURL(value: privatePlaceholder, isPrivate: true)
        }
        guard let raw = urlString?.trimmingCharacters(in: .whitespacesAndNewlines),
              !raw.isEmpty,
              let url = URL(string: raw) else {
            return RedactedURL(value: unknownPlaceholder, isPrivate: false)
        }
        return redactComponents(from: url)
    }

    /// Returns `true` when `text` contains no obvious credential, query, or fragment leaks.
    public static func isSafeForExport(_ text: String) -> Bool {
        !text.contains("?") && !text.contains("#") && !text.contains("@")
    }

    private static let allowedMediaExtensions: Set<String> = [
        "m3u8", "mp4", "mpd", "m4v", "mov", "vtt", "srt", "ts", "webm"
    ]

    private static func redactComponents(from url: URL) -> RedactedURL {
        guard let components = URLComponents(url: url, resolvingAgainstBaseURL: false),
              let scheme = components.scheme?.lowercased(),
              !scheme.isEmpty else {
            return RedactedURL(value: unknownPlaceholder, isPrivate: false)
        }

        if scheme == "file" {
            let ext = url.pathExtension.lowercased()
            let suffix = allowedMediaExtensions.contains(ext) ? ".\(ext)" : ""
            return RedactedURL(value: "file://<local>\(suffix)", isPrivate: false)
        }

        guard let host = components.host?.lowercased(), !host.isEmpty else {
            return RedactedURL(value: "\(scheme)://<redacted>", isPrivate: false)
        }

        var result = "\(scheme)://\(host)"
        if let port = components.port {
            let isDefaultPort = (scheme == "https" && port == 443) || (scheme == "http" && port == 80)
            if !isDefaultPort {
                result += ":\(port)"
            }
        }

        let path = components.path
        if !path.isEmpty && path != "/" {
            let ext = url.pathExtension.lowercased()
            if allowedMediaExtensions.contains(ext) {
                result += "/<redacted>.\(ext)"
            } else {
                result += "/<redacted>"
            }
        }

        return RedactedURL(value: result, isPrivate: false)
    }
}

/// Typed playback telemetry event payload.
public enum PlaybackDiagnosticKind: Codable, Equatable, Sendable {
    case startupLatency(milliseconds: Double)
    case stallStart
    case stallEnd(durationMilliseconds: Double)
    case variantSwitch(fromHeight: Int?, toHeight: Int?, bandwidth: Int?)
    case seekLatency(milliseconds: Double)
    case httpRecovery(attempt: Int, succeeded: Bool)

    public var label: String {
        switch self {
        case .startupLatency(let ms):
            return "Startup \(Self.formatMs(ms))"
        case .stallStart:
            return "Buffering stall started"
        case .stallEnd(let ms):
            return "Stall recovered (\(Self.formatMs(ms)))"
        case .variantSwitch(let fromHeight, let toHeight, let bandwidth):
            let fromText = fromHeight.map { "\($0)p" } ?? "Auto"
            let toText = toHeight.map { "\($0)p" } ?? "Auto"
            if let bandwidth, bandwidth > 0 {
                return "Quality \(fromText) -> \(toText) (\(max(1, bandwidth / 1000)) kbps)"
            }
            return "Quality \(fromText) -> \(toText)"
        case .seekLatency(let ms):
            return "Seek \(Self.formatMs(ms))"
        case .httpRecovery(let attempt, let succeeded):
            return "HTTP recovery #\(attempt) \(succeeded ? "succeeded" : "failed")"
        }
    }

    public var category: String {
        switch self {
        case .startupLatency: "startup"
        case .stallStart: "stall_start"
        case .stallEnd: "stall_end"
        case .variantSwitch: "variant_switch"
        case .seekLatency: "seek"
        case .httpRecovery: "http_recovery"
        }
    }

    private static func formatMs(_ ms: Double) -> String {
        guard ms.isFinite, ms >= 0 else { return "0 ms" }
        if ms >= 1000 {
            return String(format: "%.2f s", ms / 1000.0)
        }
        return "\(Int(ms.rounded())) ms"
    }
}

/// One timestamped, privacy-redacted playback diagnostic event.
public struct PlaybackDiagnosticEvent: Codable, Equatable, Sendable, Identifiable {
    public let id: UInt64
    public let timestamp: Date
    public let source: RedactedURL
    public let kind: PlaybackDiagnosticKind

    public init(
        id: UInt64 = 0,
        timestamp: Date = Date(),
        source: RedactedURL,
        kind: PlaybackDiagnosticKind
    ) {
        self.id = id
        self.timestamp = timestamp
        self.source = source
        self.kind = kind
    }
}

/// Bounded O(1) circular ring buffer for playback diagnostics with deterministic JSON and Markdown export.
public struct PlaybackDiagnosticsLog: Equatable, Sendable {
    public static let defaultCapacity = 128

    public let capacity: Int
    private var storage: [PlaybackDiagnosticEvent?]
    private var writeIndex: Int = 0
    public private(set) var count: Int = 0
    public private(set) var droppedCount: Int = 0
    private var nextEventID: UInt64 = 1

    public init(capacity: Int = defaultCapacity) {
        let bounded = max(1, capacity)
        self.capacity = bounded
        self.storage = Array(repeating: nil, count: bounded)
    }

    public var isEmpty: Bool { count == 0 }

    /// Appends an event in O(1) time, overwriting the oldest entry when at capacity.
    @discardableResult
    public mutating func record(
        kind: PlaybackDiagnosticKind,
        source: RedactedURL,
        at timestamp: Date = Date()
    ) -> PlaybackDiagnosticEvent {
        let event = PlaybackDiagnosticEvent(
            id: nextEventID,
            timestamp: timestamp,
            source: source,
            kind: kind
        )
        nextEventID &+= 1
        record(event)
        return event
    }

    /// Appends a pre-constructed event in O(1) time, overwriting the oldest entry when at capacity.
    public mutating func record(_ event: PlaybackDiagnosticEvent) {
        storage[writeIndex] = event
        writeIndex = (writeIndex + 1) % capacity
        if count < capacity {
            count += 1
        } else {
            droppedCount += 1
        }
    }

    /// Returns stored events in chronological oldest-to-newest order.
    public var events: [PlaybackDiagnosticEvent] {
        guard count > 0 else { return [] }
        var result: [PlaybackDiagnosticEvent] = []
        result.reserveCapacity(count)
        let startIndex = count < capacity ? 0 : writeIndex
        for offset in 0..<count {
            let index = (startIndex + offset) % capacity
            if let event = storage[index] {
                result.append(event)
            }
        }
        return result
    }

    /// Clears all buffered events and resets drop counters.
    public mutating func clear() {
        for index in storage.indices {
            storage[index] = nil
        }
        writeIndex = 0
        count = 0
        droppedCount = 0
    }

    /// Exports a deterministic, sorted-key ISO-8601 JSON snapshot of the buffered telemetry.
    public func exportJSON(healthReport: ABRHealthReport? = nil) -> String {
        let snapshot = ExportPayload(
            schemaVersion: 1,
            capacity: capacity,
            eventCount: count,
            droppedCount: droppedCount,
            health: healthReport.map(ExportHealth.init),
            events: events
        )
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        encoder.dateEncodingStrategy = .iso8601
        guard let data = try? encoder.encode(snapshot) else { return "{}" }
        return String(decoding: data, as: UTF8.self)
    }

    /// Exports a deterministic Markdown report suitable for bug reports and clipboard sharing.
    public func exportMarkdown(healthReport: ABRHealthReport? = nil) -> String {
        var lines: [String] = []
        lines.reserveCapacity(count + 16)
        lines.append("# OpenScreen Redacted Playback Diagnostics")
        lines.append("")
        lines.append("- Buffered Events: \(count)/\(capacity) (dropped: \(droppedCount))")
        if let healthReport {
            lines.append("- Health Status: \(healthReport.status.displayName)")
            if let startup = healthReport.startupLatencyMs {
                lines.append("- Startup Latency: \(Int(startup.rounded())) ms")
            }
            let rebufferPercent = String(format: "%.1f%%", healthReport.rebufferRatio * 100.0)
            lines.append("- Rebuffer Ratio: \(rebufferPercent) (\(healthReport.stallCount) stalls, \(Int(healthReport.totalStallDurationMs.rounded())) ms total)")
            lines.append("- Stall Frequency: \(String(format: "%.2f", healthReport.stallFrequencyPerMinute)) / min")
            lines.append("- Variant Switches: \(healthReport.variantSwitchCount) (oscillating: \(healthReport.isOscillating ? "yes" : "no"))")
            if let avgSeek = healthReport.averageSeekLatencyMs {
                lines.append("- Average Seek Latency: \(Int(avgSeek.rounded())) ms")
            }
            if healthReport.httpRecoveryAttempts > 0 {
                lines.append("- HTTP Recoveries: \(healthReport.httpRecoverySuccesses)/\(healthReport.httpRecoveryAttempts) succeeded")
            }
            if let rec = healthReport.recommendation {
                lines.append("- Recommendation: \(rec.reason)")
            }
        }
        lines.append("")
        lines.append("## Event Timeline")
        let chronological = events
        if chronological.isEmpty {
            lines.append("_No events recorded._")
        } else {
            let formatter = ISO8601DateFormatter()
            formatter.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
            formatter.timeZone = TimeZone(secondsFromGMT: 0)
            for event in chronological {
                let ts = formatter.string(from: event.timestamp)
                lines.append("- `\(ts)` [\(event.kind.category)] \(event.kind.label) — `\(event.source.value)`")
            }
        }
        return lines.joined(separator: "\n")
    }

    private struct ExportHealth: Codable {
        let status: PlaybackHealthStatus
        let startupLatencyMs: Double?
        let stallCount: Int
        let totalStallDurationMs: Double
        let rebufferRatio: Double
        let stallFrequencyPerMinute: Double
        let variantSwitchCount: Int
        let isOscillating: Bool
        let httpRecoveryAttempts: Int
        let httpRecoverySuccesses: Int
        let averageSeekLatencyMs: Double?
        let recommendationReason: String?

        init(_ report: ABRHealthReport) {
            self.status = report.status
            self.startupLatencyMs = report.startupLatencyMs
            self.stallCount = report.stallCount
            self.totalStallDurationMs = report.totalStallDurationMs
            self.rebufferRatio = report.rebufferRatio
            self.stallFrequencyPerMinute = report.stallFrequencyPerMinute
            self.variantSwitchCount = report.variantSwitchCount
            self.isOscillating = report.isOscillating
            self.httpRecoveryAttempts = report.httpRecoveryAttempts
            self.httpRecoverySuccesses = report.httpRecoverySuccesses
            self.averageSeekLatencyMs = report.averageSeekLatencyMs
            self.recommendationReason = report.recommendation?.reason
        }
    }

    private struct ExportPayload: Codable {
        let schemaVersion: Int
        let capacity: Int
        let eventCount: Int
        let droppedCount: Int
        let health: ExportHealth?
        let events: [PlaybackDiagnosticEvent]
    }
}
