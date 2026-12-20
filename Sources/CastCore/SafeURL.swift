import Foundation
public enum SafeURL {
    public static func display(_ url: URL) -> String {
        guard let host = url.host, !host.isEmpty, let scheme = url.scheme, !scheme.isEmpty else { return "Hidden address" }
        return "\(scheme)://\(host)"
    }
    public static func isNetworkMedia(_ url: URL) -> Bool {
        ["https", "http"].contains(url.scheme?.lowercased() ?? "") && !(url.host?.isEmpty ?? true) && url.user == nil && url.password == nil && url.absoluteString.utf8.count <= 8192
    }
}
