import Foundation
public enum HLSManifest {
    public static func variants(in text: String, relativeTo base: URL) -> [HLSVariant] {
        guard text.utf8.count <= 2_000_000, text.drop(while: \.isWhitespace).starts(with: "#EXTM3U") else { return [] }
        var attributes: String?
        var results: [HLSVariant] = []
        var seen: Set<URL> = []
        for raw in text.split(whereSeparator: \.isNewline) {
            let line = raw.trimmingCharacters(in: .whitespaces)
            if line.hasPrefix("#EXT-X-STREAM-INF:") {
                // None of the attributes read here are quoted, and a quoted string may contain text that looks like one.
                attributes = line.split(separator: "\"", omittingEmptySubsequences: false).enumerated()
                    .filter { $0.offset.isMultiple(of: 2) }.map(\.element).joined()
                continue
            }
            guard !line.hasPrefix("#"), !line.isEmpty, let info = attributes else { continue }
            attributes = nil
            guard let url = URL(string: line, relativeTo: base)?.absoluteURL, SafeURL.isNetworkMedia(url) else { continue }
            func value(_ key: String) -> String? {
                let target = key + "="
                var search = info.startIndex..<info.endIndex
                while let range = info.range(of: target, range: search) {
                    let atBoundary = range.lowerBound == info.startIndex || {
                        let prev = info[info.index(before: range.lowerBound)]
                        return prev == ":" || prev == "," || prev.isWhitespace
                    }()
                    if atBoundary {
                        return String(info[range.upperBound...].prefix(while: { $0 != "," }))
                    }
                    search = range.upperBound..<info.endIndex
                }
                return nil
            }
            let height = value("RESOLUTION").flatMap { Int($0.split(separator: "x").last ?? "") }
            if seen.insert(url).inserted { results.append(HLSVariant(url: url, height: height, bandwidth: value("BANDWIDTH").flatMap(Int.init))) }
        }
        return results
    }
    public static func isLive(_ text: String) -> Bool { text.contains("#EXTM3U") && text.contains("#EXTINF:") && !text.contains("#EXT-X-ENDLIST") }
}
