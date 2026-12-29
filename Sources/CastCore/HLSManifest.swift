import Foundation

public enum HLSManifest {
    private static let maxBytes = 2_000_000
    private static let streamInfPrefix = "#EXT-X-STREAM-INF:"

    public static func variants(in text: String, relativeTo base: URL) -> [HLSVariant] {
        guard text.utf8.count <= maxBytes, text.drop(while: \.isWhitespace).starts(with: "#EXTM3U") else { return [] }
        var pendingAttributes: (height: Int?, bandwidth: Int?)?
        var results: [HLSVariant] = []
        var seen: Set<URL> = []

        var lineStart = text.startIndex
        while lineStart < text.endIndex {
            let lineEnd = text[lineStart...].firstIndex(where: \.isNewline) ?? text.endIndex
            let line = trimSpaces(text[lineStart..<lineEnd])
            if lineEnd < text.endIndex {
                lineStart = text.index(after: lineEnd)
            } else {
                lineStart = text.endIndex
            }

            if line.hasPrefix(streamInfPrefix) {
                pendingAttributes = extractStreamAttributes(from: line.dropFirst(streamInfPrefix.count))
                continue
            }
            guard !line.hasPrefix("#"), !line.isEmpty, let attrs = pendingAttributes else { continue }
            pendingAttributes = nil
            guard let url = URL(string: String(line), relativeTo: base)?.absoluteURL,
                  SafeURL.isNetworkMedia(url) else { continue }
            if seen.insert(url).inserted {
                results.append(HLSVariant(url: url, height: attrs.height, bandwidth: attrs.bandwidth))
            }
        }
        return results
    }

    public static func isLive(_ text: String) -> Bool {
        text.contains("#EXTM3U") && text.contains("#EXTINF:") && !text.contains("#EXT-X-ENDLIST")
    }

    /// Single-pass attribute parser that skips quoted segments without allocating intermediate collections.
    private static func extractStreamAttributes(from payload: Substring) -> (height: Int?, bandwidth: Int?) {
        var height: Int?
        var bandwidth: Int?
        var cursor = payload.startIndex
        let end = payload.endIndex

        while cursor < end {
            var inQuotes = false
            let tokenStart = cursor
            var eqIndex: Substring.Index?

            while cursor < end {
                let ch = payload[cursor]
                if ch == "\"" {
                    inQuotes.toggle()
                } else if !inQuotes {
                    if ch == "," {
                        break
                    }
                    if ch == "=", eqIndex == nil {
                        eqIndex = cursor
                    }
                }
                cursor = payload.index(after: cursor)
            }

            if let eq = eqIndex {
                let key = trimSpaces(payload[tokenStart..<eq])
                let rawValue = trimSpaces(payload[payload.index(after: eq)..<cursor])
                if bandwidth == nil, key == "BANDWIDTH" {
                    bandwidth = Int(rawValue)
                } else if height == nil, key == "RESOLUTION" {
                    if let xIndex = rawValue.lastIndex(of: "x") {
                        height = Int(rawValue[rawValue.index(after: xIndex)...])
                    } else {
                        height = Int(rawValue)
                    }
                }
                if height != nil, bandwidth != nil {
                    break
                }
            }

            if cursor < end {
                cursor = payload.index(after: cursor)
            }
        }

        return (height, bandwidth)
    }

    private static func trimSpaces(_ slice: Substring) -> Substring {
        guard let first = slice.firstIndex(where: { !$0.isWhitespace }) else { return slice[slice.endIndex...] }
        var last = slice.endIndex
        while last > first {
            let prev = slice.index(before: last)
            if !slice[prev].isWhitespace { break }
            last = prev
        }
        return slice[first..<last]
    }
}
