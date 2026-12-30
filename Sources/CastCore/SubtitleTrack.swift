import Foundation

public enum SubtitleFormat: String, Equatable, Sendable, CaseIterable {
    case vtt
    case srt
}

public enum SubtitleValidationError: Error, Equatable, Sendable {
    case unsupportedURL
    case unsupportedFormat
    case invalidLanguageTag
    case invalidLabel
    case payloadTooLarge
    case emptyInput
    case malformedSRT(line: Int)
}

public struct SubtitleTrack: Identifiable, Equatable, Sendable, CustomStringConvertible, CustomDebugStringConvertible {
    // Deliberately not Codable: signed URLs are session-only data.
    public static let maxLabelBytes = 128
    public static let maxLanguageTagBytes = 64

    public let url: URL
    public let language: String
    public let label: String
    public let format: SubtitleFormat

    public var id: String { url.absoluteString }
    public var safeDescription: String { SafeURL.display(url) }
    public var description: String { "\(safeDescription) [\(format.rawValue), \(language)]" }
    public var debugDescription: String { description }

    public init(url: URL, language: String, label: String, format: SubtitleFormat? = nil) throws {
        guard SafeURL.isNetworkMedia(url) else {
            throw SubtitleValidationError.unsupportedURL
        }

        let resolvedFormat: SubtitleFormat
        if let format {
            resolvedFormat = format
        } else {
            switch url.pathExtension.lowercased() {
            case "vtt":
                resolvedFormat = .vtt
            case "srt":
                resolvedFormat = .srt
            default:
                throw SubtitleValidationError.unsupportedFormat
            }
        }

        let sanitizedLanguage = try Self.sanitizeLanguageTag(language)
        let trimmedLabel = label.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmedLabel.isEmpty,
              trimmedLabel.utf8.count <= Self.maxLabelBytes,
              !trimmedLabel.unicodeScalars.contains(where: { $0.properties.generalCategory == .control })
        else {
            throw SubtitleValidationError.invalidLabel
        }

        self.url = url
        self.language = sanitizedLanguage
        self.label = trimmedLabel
        self.format = resolvedFormat
    }

    public static func sanitizeLanguageTag(_ raw: String) throws -> String {
        let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty,
              trimmed.utf8.count <= maxLanguageTagBytes,
              trimmed.utf8.allSatisfy({ $0 < 0x80 })
        else {
            throw SubtitleValidationError.invalidLanguageTag
        }

        let parts = trimmed.split(separator: "-", omittingEmptySubsequences: false)
        guard let primary = parts.first,
              (2...3).contains(primary.count),
              primary.allSatisfy(\.isASCIILetter)
        else {
            throw SubtitleValidationError.invalidLanguageTag
        }

        var normalized: [String] = [primary.lowercased()]
        var seenSingleton = false
        for subtag in parts.dropFirst() {
            guard (1...8).contains(subtag.count),
                  subtag.allSatisfy({ $0.isASCIILetter || $0.isASCIINumber })
            else {
                throw SubtitleValidationError.invalidLanguageTag
            }

            if seenSingleton {
                normalized.append(subtag.lowercased())
            } else if subtag.count == 1 {
                seenSingleton = true
                normalized.append(subtag.lowercased())
            } else if subtag.count == 4, subtag.allSatisfy(\.isASCIILetter) {
                let lower = subtag.lowercased()
                normalized.append(lower.prefix(1).uppercased() + lower.dropFirst())
            } else if subtag.count == 2, subtag.allSatisfy(\.isASCIILetter) {
                normalized.append(subtag.uppercased())
            } else {
                normalized.append(subtag.lowercased())
            }
        }

        return normalized.joined(separator: "-")
    }
}

public struct SubtitleCue: Equatable, Sendable {
    public let startSeconds: Double
    public let endSeconds: Double
    public let text: String

    public init(startSeconds: Double, endSeconds: Double, text: String) {
        self.startSeconds = startSeconds
        self.endSeconds = endSeconds
        self.text = text
    }
}

public enum SubtitleConverter {
    public static let maxInputBytes = 2_000_000

    public static func cues(from payload: String, format: SubtitleFormat, maxBytes: Int = maxInputBytes) throws -> [SubtitleCue] {
        let vtt: String
        switch format {
        case .srt:
            vtt = try srtToWebVTT(payload, maxBytes: maxBytes)
        case .vtt:
            guard maxBytes > 0, payload.utf8.count <= maxBytes else {
                throw SubtitleValidationError.payloadTooLarge
            }
            vtt = payload
        }
        return parseWebVTTCues(vtt)
    }

    /// Returns the active cue text at `seconds` using O(log N) binary search for chronological cues.
    public static func activeCueText(at seconds: Double, in cues: [SubtitleCue]) -> String? {
        guard !cues.isEmpty, seconds.isFinite else { return nil }

        // Binary search for the first cue starting strictly after `seconds`.
        var lo = 0
        var hi = cues.count
        while lo < hi {
            let mid = lo + (hi - lo) / 2
            if cues[mid].startSeconds <= seconds {
                lo = mid + 1
            } else {
                hi = mid
            }
        }

        var match: String?
        if lo > 0 {
            var idx = lo - 1
            while idx >= 0 {
                let cue = cues[idx]
                if seconds >= cue.startSeconds && seconds <= cue.endSeconds {
                    match = cue.text
                } else if cue.endSeconds < seconds {
                    // Common case: contiguous or non-overlapping earlier cues end before `seconds`.
                    // Keep scanning only if an earlier cue within the overlap probe window still spans `seconds`.
                    var hasSpanningEarlier = false
                    var probe = idx - 1
                    while probe >= 0 && idx - probe <= 8 {
                        if cues[probe].endSeconds >= seconds {
                            hasSpanningEarlier = true
                            break
                        }
                        probe -= 1
                    }
                    if !hasSpanningEarlier { break }
                }
                idx -= 1
            }
        }
        return match
    }

    private static let nonCueKeywords = ["WEBVTT", "NOTE", "STYLE", "REGION"]

    private static func forEachLine(in source: Substring, _ body: (Substring) throws -> Void) rethrows {
        let utf8 = source.utf8
        var lineStart = utf8.startIndex
        var cursor = lineStart
        let end = utf8.endIndex
        while cursor < end {
            let byte = utf8[cursor]
            if byte == 0x0A || byte == 0x0D { // '\n' or '\r'
                try body(source[lineStart..<cursor])
                utf8.formIndex(after: &cursor)
                if byte == 0x0D, cursor < end, utf8[cursor] == 0x0A {
                    utf8.formIndex(after: &cursor)
                }
                lineStart = cursor
            } else {
                utf8.formIndex(after: &cursor)
            }
        }
        try body(source[lineStart..<end])
    }

    private static func isBlankASCIILine(_ line: Substring) -> Bool {
        for byte in line.utf8 where byte != 0x20 && byte != 0x09 {
            return false
        }
        return true
    }

    private static func isASCIIDigitsOnly(_ line: Substring) -> Bool {
        guard !line.isEmpty else { return false }
        for byte in line.utf8 where byte < 48 || byte > 57 {
            return false
        }
        return true
    }

    private static func hasDisallowedSRTControl(_ line: Substring) -> Bool {
        for byte in line.utf8 {
            if (byte < 0x20 && byte != 0x09) || byte == 0x7F {
                return true
            }
            if byte >= 0x80 {
                return line.unicodeScalars.contains { $0 != "\t" && $0.properties.generalCategory == .control }
            }
        }
        return false
    }

    public static func parseWebVTTCues(_ vtt: String) -> [SubtitleCue] {
        let source = vtt.hasPrefix("\u{FEFF}") ? vtt.dropFirst() : Substring(vtt)
        var current: [Substring] = []
        current.reserveCapacity(4)
        var cues: [SubtitleCue] = []

        func flushBlock() {
            guard let first = current.first else { return }
            defer { current.removeAll(keepingCapacity: true) }
            if isNonCueBlockStart(first) { return }
            var cursor = 0
            if !current[cursor].contains("-->") {
                cursor += 1
            }
            guard cursor < current.count,
                  let (startSeconds, endSeconds) = parseWebVTTTimingLine(current[cursor])
            else {
                return
            }
            var text = ""
            var hasPayload = false
            for offset in (cursor + 1)..<current.count {
                let stripped = stripWebVTTTags(current[offset])
                guard !stripped.isEmpty else { continue }
                if hasPayload { text.append("\n") }
                text.append(stripped)
                hasPayload = true
            }
            guard hasPayload else { return }
            cues.append(SubtitleCue(startSeconds: startSeconds, endSeconds: endSeconds, text: text))
        }

        forEachLine(in: source) { line in
            if isBlankASCIILine(line) {
                if !current.isEmpty { flushBlock() }
            } else {
                current.append(line)
            }
        }
        if !current.isEmpty { flushBlock() }
        return cues
    }

    /// The header, comment, style and region blocks. The keyword must stand alone or be followed by
    /// a space or tab, so a cue whose identifier merely starts with one ("NOTE1") is still a cue.
    private static func isNonCueBlockStart(_ line: Substring) -> Bool {
        for keyword in nonCueKeywords where line.hasPrefix(keyword) {
            let tail = line.utf8.dropFirst(keyword.utf8.count)
            guard let nextByte = tail.first else { return true }
            return nextByte == 0x20 || nextByte == 0x09
        }
        return false
    }

    private static func parseWebVTTTimingLine(_ line: Substring) -> (Double, Double)? {
        guard let arrowRange = line.range(of: "-->") else { return nil }
        let startRaw = line[..<arrowRange.lowerBound].trimmingASCIIWhitespace()
        let endAndSettings = line[arrowRange.upperBound...].trimmingASCIIWhitespace()
        let endRaw: Substring
        if let spaceIdx = endAndSettings.utf8.firstIndex(where: { $0 == 0x20 || $0 == 0x09 }) {
            endRaw = endAndSettings[..<spaceIdx]
        } else {
            endRaw = endAndSettings
        }
        guard let start = parseWebVTTTimestamp(startRaw),
              let end = parseWebVTTTimestamp(endRaw),
              start <= end
        else { return nil }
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
        guard count >= minDigits else { return nil }
        return value
    }

    private static func parseWebVTTTimestamp(_ raw: Substring) -> Double? {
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
            if utf8[cursor] == 0x3A { // ':'
                if firstColon == nil {
                    firstColon = cursor
                } else if secondColon == nil {
                    secondColon = cursor
                } else {
                    return nil
                }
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

    private static func stripWebVTTTags(_ line: Substring) -> String {
        var hasAngle = false
        var hasAmp = false
        for byte in line.utf8 {
            if byte == 0x3C { hasAngle = true }
            else if byte == 0x26 { hasAmp = true }
            if hasAngle && hasAmp { break }
        }
        if !hasAngle && !hasAmp {
            return String(line)
        }

        let withoutTags: Substring
        var strippedStorage = ""
        if hasAngle {
            strippedStorage.reserveCapacity(line.utf8.count)
            var index = line.startIndex
            while index < line.endIndex {
                let ch = line[index]
                if ch == "<", let close = line[index...].dropFirst().prefix(maxTagLength).firstIndex(of: ">") {
                    index = line.index(after: close)
                    continue
                }
                strippedStorage.append(ch)
                index = line.index(after: index)
            }
            if !hasAmp {
                return strippedStorage
            }
            withoutTags = strippedStorage[...]
        } else {
            withoutTags = line
        }

        return decodeWebVTTEntities(withoutTags)
    }

    private static func decodeWebVTTEntities(_ slice: Substring) -> String {
        let utf8 = slice.utf8
        var output = ""
        output.reserveCapacity(utf8.count)
        var chunkStart = utf8.startIndex
        var cursor = chunkStart
        let end = utf8.endIndex

        func matches(_ target: StaticString, at pos: String.Index) -> String.Index? {
            let len = target.utf8CodeUnitCount
            guard let targetEnd = utf8.index(pos, offsetBy: len, limitedBy: end) else { return nil }
            let matched = target.withUTF8Buffer { expected -> Bool in
                var p = pos
                for idx in 0..<len {
                    if utf8[p] != expected[idx] { return false }
                    utf8.formIndex(after: &p)
                }
                return true
            }
            return matched ? targetEnd : nil
        }

        while cursor < end {
            if utf8[cursor] == 0x26 { // '&'
                if let next = matches("&lt;", at: cursor) {
                    output.append(contentsOf: slice[chunkStart..<cursor])
                    output.append("<")
                    cursor = next
                    chunkStart = next
                    continue
                }
                if let next = matches("&gt;", at: cursor) {
                    output.append(contentsOf: slice[chunkStart..<cursor])
                    output.append(">")
                    cursor = next
                    chunkStart = next
                    continue
                }
                if let next = matches("&nbsp;", at: cursor) {
                    output.append(contentsOf: slice[chunkStart..<cursor])
                    output.append(" ")
                    cursor = next
                    chunkStart = next
                    continue
                }
                if let next = matches("&amp;", at: cursor) {
                    output.append(contentsOf: slice[chunkStart..<cursor])
                    output.append("&")
                    cursor = next
                    chunkStart = next
                    continue
                }
            }
            utf8.formIndex(after: &cursor)
        }
        if chunkStart < end {
            output.append(contentsOf: slice[chunkStart..<end])
        }
        return output
    }

    public static func srtToWebVTT(_ srt: String, maxBytes: Int = maxInputBytes) throws -> String {
        guard maxBytes > 0, srt.utf8.count <= maxBytes else {
            throw SubtitleValidationError.payloadTooLarge
        }

        let source = srt.hasPrefix("\u{FEFF}") ? srt.dropFirst() : Substring(srt)
        var currentLines: [Substring] = []
        currentLines.reserveCapacity(4)
        var currentStartLine = 1
        var output = "WEBVTT"
        output.reserveCapacity(srt.utf8.count + 16)
        var cueCount = 0

        func flushSRTBlock() throws {
            defer { currentLines.removeAll(keepingCapacity: true) }
            var cursor = 0
            if isASCIIDigitsOnly(currentLines[cursor]) {
                cursor += 1
            }
            guard cursor < currentLines.count else {
                throw SubtitleValidationError.malformedSRT(line: currentStartLine)
            }

            let timingLineNumber = currentStartLine + cursor
            let timingLine = currentLines[cursor]
            guard let (startTimestamp, endTimestamp) = parseTimingLine(timingLine) else {
                throw SubtitleValidationError.malformedSRT(line: timingLineNumber)
            }

            cursor += 1
            guard cursor < currentLines.count else {
                throw SubtitleValidationError.malformedSRT(line: timingLineNumber)
            }

            var payloadLines: [String] = []
            payloadLines.reserveCapacity(currentLines.count - cursor)
            for offset in cursor..<currentLines.count {
                let rawLine = currentLines[offset]
                if rawLine.contains("-->") || hasDisallowedSRTControl(rawLine) {
                    throw SubtitleValidationError.malformedSRT(line: currentStartLine + offset)
                }
                let cueText = webVTTCueText(rawLine)
                // Removing font tags can empty a line, and a blank line would end the cue early.
                if !cueText.isEmpty { payloadLines.append(cueText) }
            }

            output.append("\n\n")
            output.append(startTimestamp)
            output.append(" --> ")
            output.append(endTimestamp)
            output.append("\n")
            for idx in payloadLines.indices {
                if idx > 0 { output.append("\n") }
                output.append(payloadLines[idx])
            }
            cueCount += 1
        }

        var lineNumber = 0
        try forEachLine(in: source) { line in
            lineNumber += 1
            if isBlankASCIILine(line) {
                if !currentLines.isEmpty {
                    try flushSRTBlock()
                }
            } else {
                if currentLines.isEmpty {
                    currentStartLine = lineNumber
                }
                currentLines.append(line)
            }
        }
        if !currentLines.isEmpty {
            try flushSRTBlock()
        }

        guard cueCount > 0 else {
            throw SubtitleValidationError.emptyInput
        }

        output.append("\n")
        return output
    }

    private static let maxTagLength = 256
    private static let supportedTags: Set<String> = ["b", "/b", "i", "/i", "u", "/u"]

    /// Keeps the SRT styling WebVTT understands, drops `<font>`, and escapes everything else as literal text.
    private static func webVTTCueText(_ line: Substring) -> String {
        var needsEscape = false
        for byte in line.utf8 {
            if byte == 0x3C || byte == 0x3E || byte == 0x26 { // '<', '>', '&'
                needsEscape = true
                break
            }
        }
        if !needsEscape {
            return String(line)
        }

        var output = ""
        output.reserveCapacity(line.utf8.count)
        var index = line.startIndex
        while index < line.endIndex {
            let character = line[index]
            // Bounded lookahead, stopping at the next "<", keeps hostile input linear.
            if character == "<",
               let end = line[index...].dropFirst().prefix(maxTagLength).firstIndex(where: { $0 == ">" || $0 == "<" }),
               line[end] == ">" {
                let tag = line[line.index(after: index)..<end].lowercased()
                let isFont = tag == "font" || tag == "/font" || tag.hasPrefix("font ")
                if isFont || supportedTags.contains(tag) {
                    if !isFont { output += "<\(tag)>" }
                    index = line.index(after: end)
                    continue
                }
            }
            switch character {
            case "&": output += "&amp;"
            case "<": output += "&lt;"
            case ">": output += "&gt;"
            default: output.append(character)
            }
            index = line.index(after: index)
        }
        return output
    }

    // Intentionally strict: only `start --> end` without trailing positioning tokens to avoid WebVTT cue-setting injection.
    private static func parseTimingLine(_ line: Substring) -> (String, String)? {
        guard let arrowRange = line.range(of: "-->") else {
            return nil
        }

        let startRaw = line[..<arrowRange.lowerBound].trimmingASCIIWhitespace()
        let endRaw = line[arrowRange.upperBound...].trimmingASCIIWhitespace()

        guard let start = parseTimestamp(startRaw),
              let end = parseTimestamp(endRaw),
              start.milliseconds <= end.milliseconds
        else {
            return nil
        }

        return (start.formatted, end.formatted)
    }

    private static func parseTimestamp(_ raw: Substring) -> (milliseconds: Int, formatted: String)? {
        let utf8 = raw.utf8
        guard let separatorIndex = utf8.firstIndex(where: { $0 == 0x2C || $0 == 0x2E }) else {
            return nil
        }

        let msStart = utf8.index(after: separatorIndex)
        guard let millis = parseASCIIInt(utf8, from: msStart, to: utf8.endIndex, minDigits: 3, maxDigits: 3) else {
            return nil
        }

        var firstColon: String.Index?
        var secondColon: String.Index?
        var cursor = utf8.startIndex
        while cursor < separatorIndex {
            if utf8[cursor] == 0x3A { // ':'
                if firstColon == nil {
                    firstColon = cursor
                } else if secondColon == nil {
                    secondColon = cursor
                } else {
                    return nil
                }
            }
            utf8.formIndex(after: &cursor)
        }

        guard let c1 = firstColon, let c2 = secondColon else {
            return nil
        }

        let mStart = utf8.index(after: c1)
        let sStart = utf8.index(after: c2)
        guard let hours = parseASCIIInt(utf8, from: utf8.startIndex, to: c1, minDigits: 2, maxDigits: 3),
              let minutes = parseASCIIInt(utf8, from: mStart, to: c2, minDigits: 2, maxDigits: 2),
              let seconds = parseASCIIInt(utf8, from: sStart, to: separatorIndex, minDigits: 2, maxDigits: 2),
              minutes < 60, seconds < 60
        else {
            return nil
        }

        let totalMs = ((hours * 3600) + (minutes * 60) + seconds) * 1000 + millis
        let formatted = "\(raw[..<separatorIndex]).\(raw[msStart...])"
        return (totalMs, formatted)
    }
}

private extension Character {
    var isASCIILetter: Bool {
        guard let ascii = asciiValue else { return false }
        return (65...90).contains(ascii) || (97...122).contains(ascii)
    }

    var isASCIINumber: Bool {
        guard let ascii = asciiValue else { return false }
        return (48...57).contains(ascii)
    }

    var isASCIIWhitespace: Bool {
        self == " " || self == "\t"
    }
}

private extension Substring {
    func trimmingASCIIWhitespace() -> Substring {
        var start = startIndex
        while start < endIndex, self[start].isASCIIWhitespace {
            start = index(after: start)
        }
        var end = endIndex
        while end > start, self[index(before: end)].isASCIIWhitespace {
            end = index(before: end)
        }
        return self[start..<end]
    }
}
