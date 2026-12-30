import Foundation

/// A single normalized, non-overlapping chapter marker within a media stream.
public struct MediaChapter: Identifiable, Equatable, Sendable {
    public let id: String
    public let index: Int
    public let title: String
    public let startSeconds: TimeInterval
    public let endSeconds: TimeInterval

    public var duration: TimeInterval {
        max(0, endSeconds - startSeconds)
    }

    public init(
        index: Int,
        title: String,
        startSeconds: TimeInterval,
        endSeconds: TimeInterval
    ) {
        self.index = index
        self.title = title
        self.startSeconds = startSeconds
        self.endSeconds = endSeconds
        let startMillis = startSeconds.isFinite ? Int((startSeconds * 1000.0).rounded()) : 0
        self.id = "chapter-\(index)-\(startMillis)"
    }
}

/// Parses WebVTT chapter tracks and HLS `#EXT-X-DATERANGE` chapter tags into normalized,
/// sorted, non-overlapping `[MediaChapter]` with O(log N) binary-search navigation.
public enum ChapterMarkerParser: Sendable {
    public static let maxInputBytes = 1_000_000
    public static let maxTitleBytes = 256

    private static let nonCueKeywords = ["WEBVTT", "NOTE", "STYLE", "REGION"]
    private static let daterangePrefix = "#EXT-X-DATERANGE:"
    private static let programDateTimePrefix = "#EXT-X-PROGRAM-DATE-TIME:"

    /// Auto-detects HLS `#EXT-X-DATERANGE` vs WebVTT chapter payloads.
    public static func parse(_ payload: String, totalDuration: TimeInterval? = nil) -> [MediaChapter] {
        guard payload.utf8.count <= maxInputBytes else { return [] }
        if payload.contains(daterangePrefix) || payload.hasPrefix("#EXTM3U") {
            return parseHLSDateranges(payload, totalDuration: totalDuration)
        }
        return parseWebVTT(payload, totalDuration: totalDuration)
    }

    /// Parses a WebVTT chapter track (`HH:MM:SS.mmm --> HH:MM:SS.mmm` or `MM:SS.mmm --> MM:SS.mmm`)
    /// into normalized, sorted, non-overlapping `[MediaChapter]`.
    public static func parseWebVTT(_ payload: String, totalDuration: TimeInterval? = nil) -> [MediaChapter] {
        guard !payload.isEmpty, payload.utf8.count <= maxInputBytes else { return [] }
        let source = payload.hasPrefix("\u{FEFF}") ? payload.dropFirst() : Substring(payload)

        var blockLines: [Substring] = []
        blockLines.reserveCapacity(4)
        var rawChapters: [MediaChapter] = []

        func flushBlock() {
            guard let first = blockLines.first else { return }
            defer { blockLines.removeAll(keepingCapacity: true) }
            if isNonCueBlockStart(first) { return }

            var cursor = 0
            if !blockLines[cursor].contains("-->") {
                cursor += 1
            }
            guard cursor < blockLines.count,
                  let (startSeconds, endSeconds) = parseWebVTTTimingLine(blockLines[cursor]) else {
                return
            }

            var titleParts: [String] = []
            for offset in (cursor + 1)..<blockLines.count {
                let cleaned = sanitizeTitle(stripMarkupAndDecode(blockLines[offset]))
                if !cleaned.isEmpty {
                    titleParts.append(cleaned)
                }
            }
            let title = sanitizeTitle(titleParts.joined(separator: " "))
            guard !title.isEmpty else { return }
            rawChapters.append(
                MediaChapter(
                    index: rawChapters.count,
                    title: title,
                    startSeconds: startSeconds,
                    endSeconds: endSeconds
                )
            )
        }

        forEachLine(in: source) { line in
            if isBlankASCIILine(line) {
                if !blockLines.isEmpty { flushBlock() }
            } else {
                blockLines.append(line)
            }
        }
        if !blockLines.isEmpty { flushBlock() }

        return normalize(rawChapters, totalDuration: totalDuration)
    }

    /// Parses HLS `#EXT-X-DATERANGE` chapter tags into normalized, sorted, non-overlapping `[MediaChapter]`.
    public static func parseHLSDateranges(_ playlist: String, totalDuration: TimeInterval? = nil) -> [MediaChapter] {
        guard !playlist.isEmpty, playlist.utf8.count <= maxInputBytes else { return [] }
        let source = playlist.hasPrefix("\u{FEFF}") ? playlist.dropFirst() : Substring(playlist)

        struct PendingRange {
            let title: String
            let startDate: Date?
            let endDate: Date?
            let startOffset: TimeInterval?
            let duration: TimeInterval?
        }

        var anchorDate: Date?
        var earliestDate: Date?
        var pending: [PendingRange] = []

        forEachLine(in: source) { rawLine in
            let line = trimASCII(rawLine)
            guard !line.isEmpty else { return }
            if line.hasPrefix(programDateTimePrefix) {
                if anchorDate == nil {
                    let rawDate = trimASCII(line.dropFirst(programDateTimePrefix.count))
                    anchorDate = parseISO8601Date(rawDate)
                }
                return
            }
            guard line.hasPrefix(daterangePrefix) else { return }
            let attrs = parseAttributeList(line.dropFirst(daterangePrefix.count))

            let classAttr = attrs["CLASS"]?.lowercased() ?? ""
            let explicitTitle = attrs["X-CHAPTER-TITLE"]
                ?? attrs["X-TITLE"]
                ?? attrs["SCT-TITLE"]
                ?? attrs["TITLE"]
            let isChapterClass = classAttr.contains("chapter")
            guard isChapterClass || explicitTitle != nil else { return }

            let resolvedTitle = sanitizeTitle(explicitTitle ?? attrs["ID"] ?? "")
            guard !resolvedTitle.isEmpty else { return }

            let startDate = attrs["START-DATE"].flatMap { parseISO8601Date($0[...]) }
            let endDate = attrs["END-DATE"].flatMap { parseISO8601Date($0[...]) }
            let startOffset = attrs["X-START-OFFSET"].flatMap(Double.init)
            let duration = (attrs["DURATION"] ?? attrs["PLANNED-DURATION"]).flatMap(Double.init)

            if let startDate {
                if let currentEarliest = earliestDate {
                    if startDate < currentEarliest { earliestDate = startDate }
                } else {
                    earliestDate = startDate
                }
            }
            pending.append(
                PendingRange(
                    title: resolvedTitle,
                    startDate: startDate,
                    endDate: endDate,
                    startOffset: startOffset,
                    duration: duration
                )
            )
        }

        guard !pending.isEmpty else { return [] }
        let baseDate = anchorDate ?? earliestDate

        struct UnboundedChapter {
            let title: String
            let startSeconds: TimeInterval
            let explicitEndSeconds: TimeInterval?
        }

        var unbounded: [UnboundedChapter] = []
        unbounded.reserveCapacity(pending.count)

        for entry in pending {
            let startSeconds: TimeInterval
            if let explicitOffset = entry.startOffset, explicitOffset.isFinite, explicitOffset >= 0 {
                startSeconds = explicitOffset
            } else if let startDate = entry.startDate, let baseDate {
                startSeconds = max(0, startDate.timeIntervalSince(baseDate))
            } else {
                continue
            }

            let explicitEnd: TimeInterval?
            if let endDate = entry.endDate, let baseDate {
                explicitEnd = max(startSeconds, endDate.timeIntervalSince(baseDate))
            } else if let duration = entry.duration, duration.isFinite, duration > 0 {
                explicitEnd = startSeconds + duration
            } else {
                explicitEnd = nil
            }

            unbounded.append(
                UnboundedChapter(
                    title: entry.title,
                    startSeconds: startSeconds,
                    explicitEndSeconds: explicitEnd
                )
            )
        }

        unbounded.sort { lhs, rhs in
            if lhs.startSeconds != rhs.startSeconds { return lhs.startSeconds < rhs.startSeconds }
            return lhs.title < rhs.title
        }

        var rawChapters: [MediaChapter] = []
        rawChapters.reserveCapacity(unbounded.count)
        for idx in unbounded.indices {
            let item = unbounded[idx]
            let inferredEnd: TimeInterval
            if let explicit = item.explicitEndSeconds {
                inferredEnd = explicit
            } else if idx + 1 < unbounded.count {
                inferredEnd = unbounded[idx + 1].startSeconds
            } else if let totalDuration, totalDuration.isFinite, totalDuration > item.startSeconds {
                inferredEnd = totalDuration
            } else {
                // Without totalDuration on the final open-ended chapter, give a minimal positive span.
                inferredEnd = item.startSeconds + 1.0
            }
            rawChapters.append(
                MediaChapter(
                    index: idx,
                    title: item.title,
                    startSeconds: item.startSeconds,
                    endSeconds: inferredEnd
                )
            )
        }

        return normalize(rawChapters, totalDuration: totalDuration)
    }

    /// Normalizes chapters to strictly sorted, non-overlapping, positive-duration `[MediaChapter]`.
    public static func normalize(
        _ chapters: [MediaChapter],
        totalDuration: TimeInterval? = nil
    ) -> [MediaChapter] {
        guard !chapters.isEmpty else { return [] }
        let capDuration: TimeInterval? = totalDuration.flatMap { ($0.isFinite && $0 > 0) ? $0 : nil }

        var valid: [MediaChapter] = []
        valid.reserveCapacity(chapters.count)
        for chapter in chapters {
            let title = sanitizeTitle(chapter.title)
            guard !title.isEmpty,
                  chapter.startSeconds.isFinite,
                  chapter.endSeconds.isFinite,
                  chapter.startSeconds >= 0,
                  chapter.endSeconds > chapter.startSeconds else {
                continue
            }
            let clampedEnd = capDuration.map { min(chapter.endSeconds, $0) } ?? chapter.endSeconds
            guard clampedEnd > chapter.startSeconds else { continue }
            valid.append(
                MediaChapter(
                    index: 0,
                    title: title,
                    startSeconds: chapter.startSeconds,
                    endSeconds: clampedEnd
                )
            )
        }

        valid.sort { lhs, rhs in
            if lhs.startSeconds != rhs.startSeconds {
                return lhs.startSeconds < rhs.startSeconds
            }
            if lhs.endSeconds != rhs.endSeconds {
                return lhs.endSeconds < rhs.endSeconds
            }
            return lhs.title < rhs.title
        }

        var normalized: [MediaChapter] = []
        normalized.reserveCapacity(valid.count)
        for idx in valid.indices {
            let current = valid[idx]
            var effectiveStart = current.startSeconds
            if let previous = normalized.last, effectiveStart < previous.endSeconds {
                // Trim the previous chapter back to `effectiveStart` if that preserves positive duration,
                // otherwise advance the current chapter start so chapters never overlap.
                if effectiveStart > previous.startSeconds {
                    normalized[normalized.count - 1] = MediaChapter(
                        index: previous.index,
                        title: previous.title,
                        startSeconds: previous.startSeconds,
                        endSeconds: effectiveStart
                    )
                } else {
                    effectiveStart = previous.endSeconds
                }
            }
            let effectiveEnd = current.endSeconds
            guard effectiveEnd > effectiveStart else { continue }
            normalized.append(
                MediaChapter(
                    index: normalized.count,
                    title: current.title,
                    startSeconds: effectiveStart,
                    endSeconds: effectiveEnd
                )
            )
        }
        return normalized
    }

    // MARK: - O(log N) Chapter Navigation

    /// Returns the active chapter containing `seconds` (`start <= seconds < end`) in O(log N) time.
    public static func activeChapter(at seconds: TimeInterval, in chapters: [MediaChapter]) -> MediaChapter? {
        guard seconds.isFinite, seconds >= 0, !chapters.isEmpty else { return nil }
        guard let idx = rightmostChapterIndex(startingAtOrBefore: seconds, in: chapters) else {
            return nil
        }
        let candidate = chapters[idx]
        return seconds < candidate.endSeconds ? candidate : nil
    }

    /// Returns the first chapter starting strictly after `seconds` in O(log N) time.
    public static func nextChapter(after seconds: TimeInterval, in chapters: [MediaChapter]) -> MediaChapter? {
        guard seconds.isFinite, !chapters.isEmpty else { return nil }
        var low = 0
        var high = chapters.count
        while low < high {
            let mid = low + (high - low) / 2
            if chapters[mid].startSeconds <= seconds {
                low = mid + 1
            } else {
                high = mid
            }
        }
        return low < chapters.count ? chapters[low] : nil
    }

    /// Returns the chapter target for a "previous chapter" action in O(log N) time.
    ///
    /// If `seconds` is more than `rewindThreshold` past the active chapter's start, returns the
    /// active chapter (rewinding to its beginning); otherwise returns the preceding chapter.
    public static func previousChapter(
        before seconds: TimeInterval,
        in chapters: [MediaChapter],
        rewindThreshold: TimeInterval = 3.0
    ) -> MediaChapter? {
        guard seconds.isFinite, seconds >= 0, !chapters.isEmpty else { return nil }
        let safeThreshold = (rewindThreshold.isFinite && rewindThreshold >= 0) ? rewindThreshold : 3.0
        guard let idx = rightmostChapterIndex(startingAtOrBefore: seconds, in: chapters) else {
            return nil
        }
        let current = chapters[idx]
        if seconds < current.endSeconds {
            if seconds - current.startSeconds > safeThreshold {
                return current
            }
            return idx > 0 ? chapters[idx - 1] : current
        }
        // In a gap after `current`: jump back to `current`'s start.
        return current
    }

    /// Binary search for the rightmost chapter with `startSeconds <= seconds`.
    private static func rightmostChapterIndex(
        startingAtOrBefore seconds: TimeInterval,
        in chapters: [MediaChapter]
    ) -> Int? {
        var low = 0
        var high = chapters.count
        while low < high {
            let mid = low + (high - low) / 2
            if chapters[mid].startSeconds <= seconds {
                low = mid + 1
            } else {
                high = mid
            }
        }
        let idx = low - 1
        return idx >= 0 ? idx : nil
    }

    // MARK: - Internal Parsing Helpers

    private static func forEachLine(in source: Substring, _ body: (Substring) -> Void) {
        let utf8 = source.utf8
        var lineStart = utf8.startIndex
        var cursor = lineStart
        let end = utf8.endIndex
        while cursor < end {
            let byte = utf8[cursor]
            if byte == 0x0A || byte == 0x0D {
                body(source[lineStart..<cursor])
                utf8.formIndex(after: &cursor)
                if byte == 0x0D, cursor < end, utf8[cursor] == 0x0A {
                    utf8.formIndex(after: &cursor)
                }
                lineStart = cursor
            } else {
                utf8.formIndex(after: &cursor)
            }
        }
        body(source[lineStart..<end])
    }

    private static func isBlankASCIILine(_ line: Substring) -> Bool {
        for byte in line.utf8 where byte != 0x20 && byte != 0x09 {
            return false
        }
        return true
    }

    private static func trimASCII(_ slice: Substring) -> Substring {
        let utf8 = slice.utf8
        var start = utf8.startIndex
        var end = utf8.endIndex
        while start < end && (utf8[start] == 0x20 || utf8[start] == 0x09) {
            utf8.formIndex(after: &start)
        }
        while end > start {
            let prev = utf8.index(before: end)
            if utf8[prev] == 0x20 || utf8[prev] == 0x09 {
                end = prev
            } else {
                break
            }
        }
        return slice[start..<end]
    }

    private static func isNonCueBlockStart(_ line: Substring) -> Bool {
        for keyword in nonCueKeywords where line.hasPrefix(keyword) {
            let tail = line.utf8.dropFirst(keyword.utf8.count)
            guard let nextByte = tail.first else { return true }
            return nextByte == 0x20 || nextByte == 0x09
        }
        return false
    }

    private static func parseWebVTTTimingLine(_ line: Substring) -> (TimeInterval, TimeInterval)? {
        guard let arrowRange = line.range(of: "-->") else { return nil }
        let startRaw = trimASCII(line[..<arrowRange.lowerBound])
        let endAndSettings = trimASCII(line[arrowRange.upperBound...])
        let endRaw: Substring
        if let spaceIdx = endAndSettings.utf8.firstIndex(where: { $0 == 0x20 || $0 == 0x09 }) {
            endRaw = endAndSettings[..<spaceIdx]
        } else {
            endRaw = endAndSettings
        }
        guard let start = parseTimestamp(startRaw),
              let end = parseTimestamp(endRaw),
              end > start else {
            return nil
        }
        return (start, end)
    }

    private static func parseASCIIInt(
        _ utf8: Substring.UTF8View,
        from start: String.Index,
        to end: String.Index,
        minDigits: Int,
        maxDigits: Int
    ) -> Int? {
        var value = 0
        var count = 0
        var cursor = start
        while cursor < end {
            let byte = utf8[cursor]
            guard byte >= 48 && byte <= 57 else { return nil }
            count += 1
            if count > maxDigits { return nil }
            value = value * 10 + Int(byte &- 48)
            utf8.formIndex(after: &cursor)
        }
        return count >= minDigits ? value : nil
    }

    private static func parseTimestamp(_ raw: Substring) -> TimeInterval? {
        let utf8 = raw.utf8
        guard let dotIndex = utf8.firstIndex(where: { $0 == 0x2E || $0 == 0x2C }) else { return nil }
        let msStart = utf8.index(after: dotIndex)
        guard let millis = parseASCIIInt(utf8, from: msStart, to: utf8.endIndex, minDigits: 3, maxDigits: 3) else {
            return nil
        }
        var firstColon: String.Index?
        var secondColon: String.Index?
        var cursor = utf8.startIndex
        while cursor < dotIndex {
            if utf8[cursor] == 0x3A {
                if firstColon == nil { firstColon = cursor }
                else if secondColon == nil { secondColon = cursor }
                else { return nil }
            }
            utf8.formIndex(after: &cursor)
        }

        let hours: Int
        let minutes: Int
        let seconds: Int
        if let c1 = firstColon, let c2 = secondColon {
            guard let h = parseASCIIInt(utf8, from: utf8.startIndex, to: c1, minDigits: 1, maxDigits: 3),
                  let m = parseASCIIInt(utf8, from: utf8.index(after: c1), to: c2, minDigits: 2, maxDigits: 2),
                  let s = parseASCIIInt(utf8, from: utf8.index(after: c2), to: dotIndex, minDigits: 2, maxDigits: 2)
            else { return nil }
            hours = h; minutes = m; seconds = s
        } else if let c1 = firstColon {
            guard let m = parseASCIIInt(utf8, from: utf8.startIndex, to: c1, minDigits: 2, maxDigits: 2),
                  let s = parseASCIIInt(utf8, from: utf8.index(after: c1), to: dotIndex, minDigits: 2, maxDigits: 2)
            else { return nil }
            hours = 0; minutes = m; seconds = s
        } else {
            return nil
        }

        guard minutes < 60, seconds < 60 else { return nil }
        return Double(hours * 3600 + minutes * 60 + seconds) + Double(millis) / 1000.0
    }

    private static func stripMarkupAndDecode(_ line: Substring) -> String {
        let spans = WebVTTStyleParser.parseSpans(from: String(line))
        if spans.isEmpty { return "" }
        if spans.count == 1 { return spans[0].text }
        var combined = ""
        for span in spans { combined.append(span.text) }
        return combined
    }

    private static func sanitizeTitle(_ raw: String) -> String {
        let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return "" }
        var cleaned = ""
        cleaned.reserveCapacity(min(trimmed.utf8.count, maxTitleBytes))
        var byteCount = 0
        for scalar in trimmed.unicodeScalars {
            if scalar.properties.generalCategory == .control { continue }
            let scalarBytes = scalar.utf8.count
            if byteCount + scalarBytes > maxTitleBytes { break }
            cleaned.unicodeScalars.append(scalar)
            byteCount += scalarBytes
        }
        return cleaned.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    private static func parseAttributeList(_ payload: Substring) -> [String: String] {
        var result: [String: String] = [:]
        let utf8 = payload.utf8
        var cursor = utf8.startIndex
        let end = utf8.endIndex

        while cursor < end {
            while cursor < end && (utf8[cursor] == 0x20 || utf8[cursor] == 0x09 || utf8[cursor] == 0x2C) {
                utf8.formIndex(after: &cursor)
            }
            guard cursor < end else { break }

            let keyStart = cursor
            while cursor < end && utf8[cursor] != 0x3D && utf8[cursor] != 0x2C {
                utf8.formIndex(after: &cursor)
            }
            guard cursor < end, utf8[cursor] == 0x3D else {
                while cursor < end && utf8[cursor] != 0x2C { utf8.formIndex(after: &cursor) }
                continue
            }
            let key = String(trimASCII(payload[keyStart..<cursor])).uppercased()
            utf8.formIndex(after: &cursor) // skip '='

            let value: String
            if cursor < end && utf8[cursor] == 0x22 { // '"'
                utf8.formIndex(after: &cursor)
                var unescaped = ""
                while cursor < end {
                    let byte = utf8[cursor]
                    if byte == 0x5C { // '\'
                        utf8.formIndex(after: &cursor)
                        if cursor < end {
                            unescaped.append(payload[cursor])
                            utf8.formIndex(after: &cursor)
                        }
                        continue
                    }
                    if byte == 0x22 {
                        utf8.formIndex(after: &cursor)
                        break
                    }
                    unescaped.append(payload[cursor])
                    utf8.formIndex(after: &cursor)
                }
                value = unescaped
                while cursor < end && utf8[cursor] != 0x2C { utf8.formIndex(after: &cursor) }
            } else {
                let valueStart = cursor
                while cursor < end && utf8[cursor] != 0x2C { utf8.formIndex(after: &cursor) }
                value = String(trimASCII(payload[valueStart..<cursor]))
            }

            if !key.isEmpty {
                result[key] = value
            }
        }
        return result
    }

    private final class LockedISO8601Parser: @unchecked Sendable {
        private let lock = NSLock()
        private let fractional: ISO8601DateFormatter = {
            let f = ISO8601DateFormatter()
            f.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
            return f
        }()
        private let standard: ISO8601DateFormatter = {
            let f = ISO8601DateFormatter()
            f.formatOptions = [.withInternetDateTime]
            return f
        }()

        func parse(_ text: String) -> Date? {
            lock.lock()
            defer { lock.unlock() }
            if text.utf8.contains(0x2E), let date = fractional.date(from: text) {
                return date
            }
            return standard.date(from: text)
        }
    }

    private static let isoParser = LockedISO8601Parser()

    private static func parseISO8601Date(_ raw: Substring) -> Date? {
        isoParser.parse(String(trimASCII(raw)))
    }
}
