import Foundation

public enum HLSManifest {
    private static let maxBytes = 2_000_000
    private static let streamInfPrefix = "#EXT-X-STREAM-INF:"

    public static func variants(in text: String, relativeTo base: URL) -> [HLSVariant] {
        let utf8 = text.utf8
        guard utf8.count <= maxBytes, startsWithExtM3U(text) else { return [] }
        var pendingAttributes: (height: Int?, bandwidth: Int?)?
        var results: [HLSVariant] = []
        var seen: Set<URL> = []

        var lineStart = utf8.startIndex
        var cursor = lineStart
        let end = utf8.endIndex
        while lineStart < end {
            cursor = lineStart
            while cursor < end {
                let byte = utf8[cursor]
                if byte == 0x0A || byte == 0x0D { break }
                utf8.formIndex(after: &cursor)
            }
            let line = trimSpaces(text[lineStart..<cursor])
            if cursor < end {
                let breakByte = utf8[cursor]
                utf8.formIndex(after: &cursor)
                if breakByte == 0x0D, cursor < end, utf8[cursor] == 0x0A {
                    utf8.formIndex(after: &cursor)
                }
            }
            lineStart = cursor

            if line.hasPrefix(streamInfPrefix) {
                pendingAttributes = extractStreamAttributes(from: line.dropFirst(streamInfPrefix.count))
                continue
            }
            guard !line.isEmpty, line.utf8.first != 0x23, let attrs = pendingAttributes else { continue }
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
        let utf8 = text.utf8
        let end = utf8.endIndex
        var cursor = utf8.startIndex
        var hasM3U = false
        var hasInf = false

        while cursor < end {
            if utf8[cursor] == 0x23 { // '#'
                if matchesASCII("#EXT-X-ENDLIST", in: utf8, at: cursor, end: end) {
                    return false
                }
                if !hasM3U && matchesASCII("#EXTM3U", in: utf8, at: cursor, end: end) {
                    hasM3U = true
                } else if !hasInf && matchesASCII("#EXTINF:", in: utf8, at: cursor, end: end) {
                    hasInf = true
                }
            }
            utf8.formIndex(after: &cursor)
        }
        return hasM3U && hasInf
    }

    private static func startsWithExtM3U(_ text: String) -> Bool {
        let utf8 = text.utf8
        let end = utf8.endIndex
        var cursor = utf8.startIndex
        while cursor < end {
            let byte = utf8[cursor]
            if byte == 0x20 || byte == 0x09 || byte == 0x0A || byte == 0x0D {
                utf8.formIndex(after: &cursor)
            } else if byte >= 0x80 {
                return text[cursor...].drop(while: \.isWhitespace).starts(with: "#EXTM3U")
            } else {
                break
            }
        }
        return matchesASCII("#EXTM3U", in: utf8, at: cursor, end: end)
    }

    private static func matchesASCII(
        _ target: StaticString,
        in utf8: String.UTF8View,
        at pos: String.Index,
        end: String.Index
    ) -> Bool {
        let len = target.utf8CodeUnitCount
        guard utf8.index(pos, offsetBy: len, limitedBy: end) != nil else { return false }
        return target.withUTF8Buffer { expected in
            var p = pos
            for idx in 0..<len {
                if utf8[p] != expected[idx] { return false }
                utf8.formIndex(after: &p)
            }
            return true
        }
    }

    /// Single-pass UTF-8 attribute parser that skips quoted segments without allocating intermediate collections.
    private static func extractStreamAttributes(from payload: Substring) -> (height: Int?, bandwidth: Int?) {
        let utf8 = payload.utf8
        var height: Int?
        var bandwidth: Int?
        var cursor = utf8.startIndex
        let end = utf8.endIndex

        while cursor < end {
            var inQuotes = false
            let tokenStart = cursor
            var eqIndex: String.Index?

            while cursor < end {
                let byte = utf8[cursor]
                if byte == 0x22 { // '"'
                    inQuotes.toggle()
                } else if !inQuotes {
                    if byte == 0x2C { // ','
                        break
                    }
                    if byte == 0x3D, eqIndex == nil { // '='
                        eqIndex = cursor
                    }
                }
                utf8.formIndex(after: &cursor)
            }

            if let eq = eqIndex {
                let key = trimSpaces(payload[tokenStart..<eq])
                let rawValue = trimSpaces(payload[utf8.index(after: eq)..<cursor])
                if bandwidth == nil, key == "BANDWIDTH" {
                    bandwidth = Int(rawValue)
                } else if height == nil, key == "RESOLUTION" {
                    if let xIndex = rawValue.utf8.lastIndex(of: 0x78) { // 'x'
                        height = Int(rawValue[rawValue.utf8.index(after: xIndex)...])
                    } else {
                        height = Int(rawValue)
                    }
                }
                if height != nil, bandwidth != nil {
                    break
                }
            }

            if cursor < end {
                utf8.formIndex(after: &cursor)
            }
        }

        return (height, bandwidth)
    }

    private static func trimSpaces(_ slice: Substring) -> Substring {
        let utf8 = slice.utf8
        var start = utf8.startIndex
        var end = utf8.endIndex
        while start < end {
            let byte = utf8[start]
            if byte == 0x20 || byte == 0x09 || byte == 0x0D {
                utf8.formIndex(after: &start)
            } else if byte >= 0x80 {
                return trimUnicodeSpaces(slice[start..<end])
            } else {
                break
            }
        }
        while end > start {
            let prev = utf8.index(before: end)
            let byte = utf8[prev]
            if byte == 0x20 || byte == 0x09 || byte == 0x0D {
                end = prev
            } else if byte >= 0x80 {
                return trimUnicodeSpaces(slice[start..<end])
            } else {
                break
            }
        }
        return slice[start..<end]
    }

    private static func trimUnicodeSpaces(_ slice: Substring) -> Substring {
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
