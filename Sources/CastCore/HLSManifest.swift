import Foundation
public enum HLSManifest {
    public static func variants(in text: String, relativeTo base: URL) -> [HLSVariant] {
        guard text.utf8.count <= 2_000_000, text.trimmingCharacters(in: .whitespacesAndNewlines).hasPrefix("#EXTM3U") else { return [] }
        var attributes: String?
        var results: [HLSVariant] = []
        var seen: Set<URL> = []
        for raw in text.split(whereSeparator: \.isNewline) {
            let line = raw.trimmingCharacters(in: .whitespaces)
            if line.hasPrefix("#EXT-X-STREAM-INF:") { attributes = line; continue }
            guard !line.hasPrefix("#"), !line.isEmpty, let info = attributes else { continue }
            attributes = nil
            guard let url = URL(string: line, relativeTo: base)?.absoluteURL, SafeURL.isNetworkMedia(url) else { continue }
            func value(_ key: String) -> String? {
                guard let range = info.range(of: key + "=") else { return nil }
                return String(info[range.upperBound...].prefix(while: { $0 != "," }))
            }
            let height = value("RESOLUTION").flatMap { Int($0.split(separator: "x").last ?? "") }
            if seen.insert(url).inserted { results.append(HLSVariant(url: url, height: height, bandwidth: value("BANDWIDTH").flatMap(Int.init))) }
        }
        return results
    }
    public static func isLive(_ text: String) -> Bool { text.contains("#EXTM3U") && text.contains("#EXTINF:") && !text.contains("#EXT-X-ENDLIST") }
}
