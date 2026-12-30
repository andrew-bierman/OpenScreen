import Foundation

/// Horizontal cue alignment from WebVTT cue settings (`align:`).
public enum WebVTTCueAlignment: String, Equatable, Sendable {
    case start
    case center
    case end
    case left
    case right
}

/// Vertical writing direction from WebVTT cue settings (`vertical:`).
public enum WebVTTVerticalDirection: String, Equatable, Sendable {
    case rl
    case lr
}

/// Parsed, clamped WebVTT cue-settings header (`line`, `position`, `align`, `size`, `vertical`).
public struct WebVTTCueSettings: Equatable, Sendable {
    public let linePercent: Double?
    public let positionPercent: Double?
    public let sizePercent: Double?
    public let alignment: WebVTTCueAlignment?
    public let vertical: WebVTTVerticalDirection?

    public init(
        linePercent: Double? = nil,
        positionPercent: Double? = nil,
        sizePercent: Double? = nil,
        alignment: WebVTTCueAlignment? = nil,
        vertical: WebVTTVerticalDirection? = nil
    ) {
        self.linePercent = linePercent
        self.positionPercent = positionPercent
        self.sizePercent = sizePercent
        self.alignment = alignment
        self.vertical = vertical
    }

    public static let `default` = WebVTTCueSettings()
}

/// Inline styling flags carried by one `SubtitleSpan` run.
public struct SubtitleSpanStyle: OptionSet, Equatable, Hashable, Sendable {
    public let rawValue: UInt8

    public init(rawValue: UInt8) {
        self.rawValue = rawValue
    }

    public static let bold = SubtitleSpanStyle(rawValue: 1 << 0)
    public static let italic = SubtitleSpanStyle(rawValue: 1 << 1)
    public static let underline = SubtitleSpanStyle(rawValue: 1 << 2)
}

/// One sanitized, entity-decoded inline run from a WebVTT/SRT cue body.
public struct SubtitleSpan: Equatable, Hashable, Sendable {
    public let text: String
    public let style: SubtitleSpanStyle
    public let voice: String?
    public let classes: [String]

    public init(
        text: String,
        style: SubtitleSpanStyle = [],
        voice: String? = nil,
        classes: [String] = []
    ) {
        self.text = text
        self.style = style
        self.voice = voice
        self.classes = classes
    }
}

/// Single-pass WebVTT cue-settings parser, inline span parser (`<b>`, `<i>`, `<u>`, `<v Speaker>`, `<c.class>`),
/// XSS/unknown-tag sanitizer, and non-double-decoding HTML entity decoder.
public enum WebVTTStyleParser: Sendable {
    /// Parses WebVTT cue settings trailing a cue timing line (e.g. `"line:85% position:50% align:center size:80%"`).
    public static func parseCueSettings(_ raw: String) -> WebVTTCueSettings {
        guard !raw.isEmpty else { return .default }

        var linePercent: Double?
        var positionPercent: Double?
        var sizePercent: Double?
        var alignment: WebVTTCueAlignment?
        var vertical: WebVTTVerticalDirection?

        for token in raw.split(whereSeparator: \.isWhitespace) {
            guard let colon = token.firstIndex(of: ":") else { continue }
            let key = token[..<colon].lowercased()
            let rawValue = token[token.index(after: colon)...]
            guard !rawValue.isEmpty else { continue }

            switch key {
            case "line":
                // Strip optional alignment suffix (e.g. `85%,end`).
                let firstPart = rawValue.split(separator: ",", maxSplits: 1).first ?? rawValue
                if firstPart.hasSuffix("%"),
                   let pct = Double(firstPart.dropLast()),
                   pct.isFinite {
                    linePercent = min(100, max(0, pct))
                }
            case "position":
                let firstPart = rawValue.split(separator: ",", maxSplits: 1).first ?? rawValue
                if firstPart.hasSuffix("%"),
                   let pct = Double(firstPart.dropLast()),
                   pct.isFinite {
                    positionPercent = min(100, max(0, pct))
                }
            case "size":
                if rawValue.hasSuffix("%"),
                   let pct = Double(rawValue.dropLast()),
                   pct.isFinite {
                    sizePercent = min(100, max(0, pct))
                }
            case "align":
                let lower = rawValue.lowercased()
                if lower == "middle" {
                    alignment = .center
                } else {
                    alignment = WebVTTCueAlignment(rawValue: lower)
                }
            case "vertical":
                vertical = WebVTTVerticalDirection(rawValue: rawValue.lowercased())
            default:
                break
            }
        }

        return WebVTTCueSettings(
            linePercent: linePercent,
            positionPercent: positionPercent,
            sizePercent: sizePercent,
            alignment: alignment,
            vertical: vertical
        )
    }

    /// Parses inline WebVTT tags into safe `SubtitleSpan` runs while stripping `<script>`/`<style>` blocks,
    /// unknown tags, and decoding WebVTT HTML entities in a single pass without double-decoding.
    public static func parseSpans(from cueText: String) -> [SubtitleSpan] {
        guard !cueText.isEmpty else { return [] }
        // Fast path when cue has neither tags nor entities.
        if !cueText.contains("<") && !cueText.contains("&") {
            return [SubtitleSpan(text: cueText)]
        }

        enum OpenTag {
            case bold
            case italic
            case underline
            case voice(String?)
            case classes([String])
        }

        var stack: [OpenTag] = []
        var spans: [SubtitleSpan] = []
        var buffer = ""
        var droppedBlockTag: String?

        func activeStyle() -> (style: SubtitleSpanStyle, voice: String?, classes: [String]) {
            var style: SubtitleSpanStyle = []
            var voice: String?
            var classes: [String] = []
            for entry in stack {
                switch entry {
                case .bold: style.insert(.bold)
                case .italic: style.insert(.italic)
                case .underline: style.insert(.underline)
                case .voice(let name): voice = name
                case .classes(let names): classes.append(contentsOf: names)
                }
            }
            return (style, voice, classes)
        }

        func flushBuffer() {
            guard !buffer.isEmpty else { return }
            let decoded = decodeEntities(buffer)
            buffer.removeAll(keepingCapacity: true)
            guard !decoded.isEmpty else { return }
            let active = activeStyle()
            if let last = spans.last,
               last.style == active.style,
               last.voice == active.voice,
               last.classes == active.classes {
                spans[spans.count - 1] = SubtitleSpan(
                    text: last.text + decoded,
                    style: last.style,
                    voice: last.voice,
                    classes: last.classes
                )
            } else {
                spans.append(SubtitleSpan(
                    text: decoded,
                    style: active.style,
                    voice: active.voice,
                    classes: active.classes
                ))
            }
        }

        var idx = cueText.startIndex
        while idx < cueText.endIndex {
            let ch = cueText[idx]
            if ch == "<", let close = cueText[cueText.index(after: idx)...].firstIndex(of: ">") {
                let rawTag = cueText[cueText.index(after: idx)..<close].trimmingCharacters(in: .whitespacesAndNewlines)
                idx = cueText.index(after: close)

                let isClosing = rawTag.hasPrefix("/")
                let tagBody = isClosing ? String(rawTag.dropFirst()).trimmingCharacters(in: .whitespaces) : rawTag

                // Split tag name + optional `.class` list + optional space-separated annotation (e.g. `v.loud Alice`).
                let firstSpace = tagBody.firstIndex(where: \.isWhitespace)
                let head = firstSpace.map { String(tagBody[..<$0]) } ?? tagBody
                let annotation = firstSpace.map { tagBody[$0...].trimmingCharacters(in: .whitespacesAndNewlines) }
                let dotParts = head.split(separator: ".", omittingEmptySubsequences: true)
                let tagName = dotParts.first?.lowercased() ?? ""
                let dotClasses = dotParts.dropFirst().map(String.init).filter(isSafeClassName)

                if let blocked = droppedBlockTag {
                    if isClosing && tagName == blocked {
                        droppedBlockTag = nil
                    }
                    continue
                }

                if !isClosing && (tagName == "script" || tagName == "style") {
                    flushBuffer()
                    droppedBlockTag = tagName
                    continue
                }

                if isClosing {
                    switch tagName {
                    case "b":
                        flushBuffer()
                        removeLastMatching(&stack) { if case .bold = $0 { return true }; return false }
                    case "i":
                        flushBuffer()
                        removeLastMatching(&stack) { if case .italic = $0 { return true }; return false }
                    case "u":
                        flushBuffer()
                        removeLastMatching(&stack) { if case .underline = $0 { return true }; return false }
                    case "v":
                        flushBuffer()
                        removeLastMatching(&stack) { if case .voice = $0 { return true }; return false }
                    case "c":
                        flushBuffer()
                        removeLastMatching(&stack) { if case .classes = $0 { return true }; return false }
                    default:
                        break
                    }
                } else {
                    switch tagName {
                    case "b":
                        flushBuffer()
                        stack.append(.bold)
                    case "i":
                        flushBuffer()
                        stack.append(.italic)
                    case "u":
                        flushBuffer()
                        stack.append(.underline)
                    case "v":
                        flushBuffer()
                        let cleanedVoice = annotation.flatMap { val -> String? in
                            let decoded = decodeEntities(val).trimmingCharacters(in: .whitespacesAndNewlines)
                            return decoded.isEmpty ? nil : decoded
                        }
                        if !dotClasses.isEmpty {
                            stack.append(.classes(dotClasses))
                        }
                        stack.append(.voice(cleanedVoice))
                    case "c":
                        flushBuffer()
                        if !dotClasses.isEmpty {
                            stack.append(.classes(dotClasses))
                        }
                    default:
                        // Strip unknown/unsafe tags while preserving inner plain text.
                        break
                    }
                }
            } else {
                if droppedBlockTag == nil {
                    buffer.append(ch)
                }
                idx = cueText.index(after: idx)
            }
        }

        if droppedBlockTag == nil {
            flushBuffer()
        }
        return spans
    }

    /// Convenience helper returning concatenated plain text across all parsed spans.
    public static func plainText(from cueText: String) -> String {
        parseSpans(from: cueText).map(\.text).joined()
    }

    /// Single-pass WebVTT HTML entity decoder (`&amp;`, `&lt;`, `&gt;`, `&nbsp;`, `&lrm;`, `&rlm;`, `&quot;`, `&#39;`)
    /// guaranteed never to double-decode (e.g. `&amp;lt;` decodes strictly to `&lt;`).
    public static func decodeEntities(_ text: String) -> String {
        guard text.contains("&") else { return text }

        var output = ""
        output.reserveCapacity(text.count)
        var idx = text.startIndex
        while idx < text.endIndex {
            let ch = text[idx]
            if ch == "&", let semi = text[idx...].firstIndex(of: ";") {
                let entity = text[text.index(after: idx)..<semi]
                let replacement: String?
                switch entity {
                case "amp": replacement = "&"
                case "lt": replacement = "<"
                case "gt": replacement = ">"
                case "nbsp": replacement = "\u{00A0}"
                case "lrm": replacement = "\u{200E}"
                case "rlm": replacement = "\u{200F}"
                case "quot": replacement = "\""
                case "#39", "apos": replacement = "'"
                default: replacement = nil
                }
                if let replacement {
                    output.append(replacement)
                    idx = text.index(after: semi)
                    continue
                }
            }
            output.append(ch)
            idx = text.index(after: idx)
        }
        return output
    }

    private static func isSafeClassName(_ name: String) -> Bool {
        guard !name.isEmpty, name.count <= 64 else { return false }
        return name.unicodeScalars.allSatisfy { scalar in
            let v = scalar.value
            return (v >= 0x30 && v <= 0x39)
                || (v >= 0x41 && v <= 0x5A)
                || (v >= 0x61 && v <= 0x7A)
                || v == 0x2D || v == 0x5F
        }
    }

    private static func removeLastMatching<T>(_ array: inout [T], where predicate: (T) -> Bool) {
        if let idx = array.lastIndex(where: predicate) {
            array.remove(at: idx)
        }
    }
}
