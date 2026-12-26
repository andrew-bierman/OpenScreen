import Foundation

extension HLSManifest {
    /// Media links are signed, session-only data and can come from private tabs. The manifest request
    /// therefore keeps no cache, cookies or credentials on disk, unlike `URLSession.shared`.
    static func fetchConfiguration() -> URLSessionConfiguration {
        let configuration = URLSessionConfiguration.ephemeral
        configuration.urlCache = nil
        configuration.urlCredentialStorage = nil
        configuration.timeoutIntervalForRequest = 15
        // The request timeout resets on every byte, so an endless response needs a total limit.
        configuration.timeoutIntervalForResource = 20
        return configuration
    }

    /// The variants of the master playlist at `url`, or none when it cannot be read.
    public static func fetchVariants(from url: URL) async -> [HLSVariant] {
        await fetchVariants(from: url, configuration: fetchConfiguration())
    }

    static func fetchVariants(from url: URL, configuration: URLSessionConfiguration) async -> [HLSVariant] {
        guard SafeURL.isNetworkMedia(url) else { return [] }
        let session = URLSession(configuration: configuration)
        defer { session.finishTasksAndInvalidate() }
        guard let (data, response) = try? await session.data(for: URLRequest(url: url)),
              data.count <= 2_000_000 else { return [] }
        if let http = response as? HTTPURLResponse, !(200..<300).contains(http.statusCode) { return [] }
        let baseURL = response.url ?? url
        guard SafeURL.isNetworkMedia(baseURL), let text = String(data: data, encoding: .utf8) else { return [] }
        return variants(in: text, relativeTo: baseURL)
    }
}
