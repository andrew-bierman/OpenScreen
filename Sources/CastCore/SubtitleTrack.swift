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

        // Fast path: if `seconds` is before the first cue (and cues are chronological), check
        // only when unsorted; otherwise return nil immediately.
        var match: String?
        if lo > 0 {
            var idx = lo - 1
            while idx >= 0 {
                let cue = cues[idx]
                if seconds >= cue.startSeconds && seconds <= cue.endSeconds {
                    match = cue.text
                } else if match != nil && idx > 0 && cues[idx - 1].endSeconds < cue.startSeconds {
                    break
                }
                if match == nil && cue.endSeconds < seconds && idx == lo - 1 {
                    // Common case: we landed in a gap between non-overlapping cues.
                    // Keep scanning only if an earlier cue could still span past `cue.endSeconds`.
                    var hasOverlap = false
                    var probe = idx - 1
                    while probe >= 0 && idx - probe <= 8 {
                        if cues[probe].endSeconds >= seconds {
                            hasOverlap = true
                            break
                        }
                        probe -= 1
                    }
                    if !hasOverlap { return nil }
                }
                idx -= 1
            }
        }
        return match
    }

    public static func parseWebVTTCues(_ vtt: String) -> [SubtitleCue] {
        let source = vtt.hasPrefix("\u{FEFF}") ? vtt.dropFirst() : Substring(vtt)
        let lines = source.split(omittingEmptySubsequences: false, whereSeparator: { $0 == "\n" || $0 == "\r" || $0 == "\r\n" })
        var blocks: [[Substring]] = []
        var current: [Substring] = []
        for line in lines {
            if line.allSatisfy(\.isASCIIWhitespace) {
                if !current.isEmpty {
                    blocks.append(current)
                    current.removeAll(keepingCapacity: true)
                }
            } else {
                current.append(line)
            }
        }
        if !current.isEmpty { blocks.append(current) }

        var cues: [SubtitleCue] = []
        for block in blocks {
            guard let first = block.first else { continue }
            if isNonCueBlockStart(first) { continue }
            var cursor = 0
            if !block[cursor].contains("-->") {
                cursor += 1
            }
            guard cursor < block.count,
                  let (startSeconds, endSeconds) = parseWebVTTTimingLine(block[cursor])
            else {
                continue
            }
            let payloadLines = block[(cursor + 1)...].map { stripWebVTTTags($0) }.filter { !$0.isEmpty }
            guard !payloadLines.isEmpty else { continue }
            cues.append(SubtitleCue(startSeconds: startSeconds, endSeconds: endSeconds, text: payloadLines.joined(separator: "\n")))
        }
        return cues
    }

    /// The header, comment, style and region blocks. The keyword must stand alone or be followed by
    /// a space or tab, so a cue whose identifier merely starts with one ("NOTE1") is still a cue.
    private static func isNonCueBlockStart(_ line: Substring) -> Bool {
        for keyword in ["WEBVTT", "NOTE", "STYLE", "REGION"] where line.hasPrefix(keyword) {
            guard let next = line.dropFirst(keyword.count).first else { return true }
            return next.isASCIIWhitespace
        }
        return false
    }

    private static func parseWebVTTTimingLine(_ line: Substring) -> (Double, Double)? {
        guard let arrowRange = line.range(of: "-->") else { return nil }
        let startRaw = line[..<arrowRange.lowerBound].trimmingASCIIWhitespace()
        let endAndSettings = line[arrowRange.upperBound...].trimmingASCIIWhitespace()
        let endRaw = endAndSettings.split(maxSplits: 1, whereSeparator: \.isASCIIWhitespace).first ?? endAndSettings
        guard let start = parseWebVTTTimestamp(startRaw),
              let end = parseWebVTTTimestamp(endRaw),
              start <= end
        else { return nil }
        return (start, end)
    }

    private static func parseWebVTTTimestamp(_ raw: Substring) -> Double? {
        guard let dotIndex = raw.firstIndex(where: { $0 == "." || $0 == "," }) else { return nil }
        let hmsPart = raw[..<dotIndex]
        let msPart = raw[raw.index(after: dotIndex)...]
        guard msPart.count == 3, msPart.allSatisfy(\.isASCIINumber), let millis = Int(msPart) else { return nil }
        let parts = hmsPart.split(separator: ":", omittingEmptySubsequences: false)
        let hours: Int
        let minutesPart: Substring
        let secondsPart: Substring
        if parts.count == 3 {
            guard (1...3).contains(parts[0].count), parts[0].allSatisfy(\.isASCIINumber),
                  let h = Int(parts[0]) else { return nil }
            hours = h; minutesPart = parts[1]; secondsPart = parts[2]
        } else if parts.count == 2 {
            hours = 0; minutesPart = parts[0]; secondsPart = parts[1]
        } else {
            return nil
        }
        guard minutesPart.count == 2, minutesPart.allSatisfy(\.isASCIINumber),
              secondsPart.count == 2, secondsPart.allSatisfy(\.isASCIINumber),
              let minutes = Int(minutesPart), (0..<60).contains(minutes),
              let seconds = Int(secondsPart), (0..<60).contains(seconds)
        else { return nil }
        return Double(hours * 3600 + minutes * 60 + seconds) + Double(millis) / 1000.0
    }

    private static func stripWebVTTTags(_ line: Substring) -> String {
        var result = ""
        var index = line.startIndex
        while index < line.endIndex {
            let ch = line[index]
            if ch == "<", let close = line[index...].dropFirst().prefix(maxTagLength).firstIndex(of: ">") {
                index = line.index(after: close)
                continue
            }
            result.append(ch)
            index = line.index(after: index)
        }
        return result
            .replacingOccurrences(of: "&lt;", with: "<")
            .replacingOccurrences(of: "&gt;", with: ">")
            .replacingOccurrences(of: "&nbsp;", with: " ")
            // Last, so an escaped "&amp;lt;" becomes the literal text "&lt;" and is not decoded twice.
            .replacingOccurrences(of: "&amp;", with: "&")
    }

    public static func srtToWebVTT(_ srt: String, maxBytes: Int = maxInputBytes) throws -> String {
        guard maxBytes > 0, srt.utf8.count <= maxBytes else {
            throw SubtitleValidationError.payloadTooLarge
        }

        let source = srt.hasPrefix("\u{FEFF}") ? srt.dropFirst() : Substring(srt)
        let lines = source.split(omittingEmptySubsequences: false, whereSeparator: { $0 == "\n" || $0 == "\r" || $0 == "\r\n" })
        var blocks: [(startLine: Int, lines: [Substring])] = []
        var currentLines: [Substring] = []
        var currentStartLine = 1

        for (index, line) in lines.enumerated() {
            let lineNumber = index + 1
            if line.allSatisfy(\.isASCIIWhitespace) {
                if !currentLines.isEmpty {
                    blocks.append((currentStartLine, currentLines))
                    currentLines.removeAll(keepingCapacity: true)
                }
            } else {
                if currentLines.isEmpty {
                    currentStartLine = lineNumber
                }
                currentLines.append(line)
            }
        }
        if !currentLines.isEmpty {
            blocks.append((currentStartLine, currentLines))
        }

        guard !blocks.isEmpty else {
            throw SubtitleValidationError.emptyInput
        }

        var renderedCues: [String] = []
        renderedCues.reserveCapacity(blocks.count)

        for block in blocks {
            var cursor = 0
            let blockLines = block.lines

            if blockLines[cursor].allSatisfy(\.isASCIINumber), !blockLines[cursor].isEmpty {
                cursor += 1
            }

            guard cursor < blockLines.count else {
                throw SubtitleValidationError.malformedSRT(line: block.startLine)
            }

            let timingLineNumber = block.startLine + cursor
            let timingLine = blockLines[cursor]
            guard let (startTimestamp, endTimestamp) = parseTimingLine(timingLine) else {
                throw SubtitleValidationError.malformedSRT(line: timingLineNumber)
            }

            cursor += 1
            guard cursor < blockLines.count else {
                throw SubtitleValidationError.malformedSRT(line: timingLineNumber)
            }

            var payloadLines: [String] = []
            payloadLines.reserveCapacity(blockLines.count - cursor)
            for offset in cursor..<blockLines.count {
                let rawLine = blockLines[offset]
                if rawLine.contains("-->") || rawLine.unicodeScalars.contains(where: { $0 != "\t" && $0.properties.generalCategory == .control }) {
                    throw SubtitleValidationError.malformedSRT(line: block.startLine + offset)
                }
                let cueText = webVTTCueText(rawLine)
                // Removing font tags can empty a line, and a blank line would end the cue early.
                if !cueText.isEmpty { payloadLines.append(cueText) }
            }

            let cue = "\(startTimestamp) --> \(endTimestamp)\n" + payloadLines.joined(separator: "\n")
            renderedCues.append(cue)
        }

        return "WEBVTT\n\n" + renderedCues.joined(separator: "\n\n") + "\n"
    }

    private static let maxTagLength = 256
    private static let supportedTags: Set<String> = ["b", "/b", "i", "/i", "u", "/u"]

    /// Keeps the SRT styling WebVTT understands, drops `<font>`, and escapes everything else as literal text.
    private static func webVTTCueText(_ line: Substring) -> String {
        var output = ""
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
        let separatorIndex = raw.firstIndex(where: { $0 == "," || $0 == "." })
        guard let separatorIndex else {
            return nil
        }

        let hmsPart = raw[..<separatorIndex]
        let msPart = raw[raw.index(after: separatorIndex)...]
        guard msPart.count == 3, msPart.allSatisfy(\.isASCIINumber), let millis = Int(msPart) else {
            return nil
        }

        let components = hmsPart.split(separator: ":", omittingEmptySubsequences: false)
        guard components.count == 3 else {
            return nil
        }

        let hoursPart = components[0]
        let minutesPart = components[1]
        let secondsPart = components[2]

        guard (2...3).contains(hoursPart.count), hoursPart.allSatisfy(\.isASCIINumber),
              minutesPart.count == 2, minutesPart.allSatisfy(\.isASCIINumber),
              secondsPart.count == 2, secondsPart.allSatisfy(\.isASCIINumber),
              let hours = Int(hoursPart),
              let minutes = Int(minutesPart), (0..<60).contains(minutes),
              let seconds = Int(secondsPart), (0..<60).contains(seconds)
        else {
            return nil
        }

        let totalMs = ((hours * 3600) + (minutes * 60) + seconds) * 1000 + millis
        let formatted = "\(hoursPart):\(minutesPart):\(secondsPart).\(msPart)"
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
