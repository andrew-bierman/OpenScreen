import Foundation

public enum SafeURL {
    public static func display(_ url: URL) -> String {
        guard let host = url.host, !host.isEmpty, let scheme = url.scheme, !scheme.isEmpty else { return "Hidden address" }
        return "\(scheme)://\(host)"
    }

    public static func isNetworkMedia(_ url: URL) -> Bool {
        guard let scheme = url.scheme, isHTTPOrHTTPS(scheme),
              let host = url.host, !host.isEmpty,
              url.user == nil, url.password == nil,
              url.absoluteString.utf8.count <= 8192
        else { return false }
        return true
    }

    private static func isHTTPOrHTTPS(_ scheme: String) -> Bool {
        let utf8 = scheme.utf8
        let count = utf8.count
        guard count == 4 || count == 5 else { return false }
        var iterator = utf8.makeIterator()
        guard let b0 = iterator.next(), (b0 | 0x20) == 104, // 'h'
              let b1 = iterator.next(), (b1 | 0x20) == 116, // 't'
              let b2 = iterator.next(), (b2 | 0x20) == 116, // 't'
              let b3 = iterator.next(), (b3 | 0x20) == 112  // 'p'
        else { return false }
        if count == 4 { return true }
        guard let b4 = iterator.next(), (b4 | 0x20) == 115 else { return false } // 's'
        return true
    }
}
