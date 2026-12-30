import CastCore
import Foundation
import Observation

@MainActor @Observable
final class BrowserLibrary {
    private(set) var bookmarks: [BrowserRecord] = []
    private(set) var history: [BrowserRecord] = []
    @ObservationIgnored private var bookmarkURLs: Set<URL> = []
    @ObservationIgnored private var historyURLs: Set<URL> = []
    private let defaults: UserDefaults
    /// Bookmarks have no limit: the person chose to keep each one.
    private static let historyLimit = 200
    private static let encoder = JSONEncoder()
    private static let decoder = JSONDecoder()

    static func filter(_ records: [BrowserRecord], matching query: String) -> [BrowserRecord] {
        guard !query.isEmpty else { return records }
        return records.filter { $0.matches(query: query) }
    }

    init(defaults: UserDefaults = .standard) {
        self.defaults = defaults
        bookmarks = Self.read("browser.bookmarks", defaults: defaults)
        history = Array(Self.read("browser.history", defaults: defaults).prefix(Self.historyLimit))
        bookmarkURLs = Set(bookmarks.map(\.url))
        historyURLs = Set(history.map(\.url))
    }

    func isBookmarked(url: URL) -> Bool {
        guard let sanitized = SavedAddressPolicy.sanitize(url) else { return false }
        return bookmarkURLs.contains(sanitized)
    }

    /// O(1) lookup for a `BrowserRecord.url` that was already sanitized by `SavedAddressPolicy`.
    func isBookmarked(sanitizedURL: URL) -> Bool {
        bookmarkURLs.contains(sanitizedURL)
    }

    func bookmark(_ tab: BrowserTab) {
        guard !tab.isPrivate, let url = tab.webView.url else { return }
        let fallbackTitle = tab.title == "New Tab" ? nil : tab.title
        let resolvedTitle = tab.pageTitle ?? fallbackTitle ?? url.host ?? "Website"
        bookmark(url: url, title: resolvedTitle)
    }

    func bookmark(url: URL, title: String) {
        guard let record = BrowserRecord(url: url, title: title) else { return }
        if !bookmarkURLs.insert(record.url).inserted {
            bookmarks.removeAll { $0.url == record.url }
        }
        bookmarks.insert(record, at: 0)
        saveBookmarks()
    }

    func visited(_ tab: BrowserTab) {
        guard !tab.isPrivate, let url = tab.webView.url else { return }
        visited(url: url, title: tab.pageTitle ?? "")
    }

    func titleChanged(_ tab: BrowserTab) {
        // While the next page loads, webView.url can already name it but the title is still the old one.
        guard !tab.isPrivate, let url = tab.visitedURL, url == tab.webView.url, let title = tab.pageTitle else { return }
        fillMissingTitle(title, for: url)
    }

    /// Completes a visit saved before its title arrived. Later title changes are ignored,
    /// so a page that animates its title cannot cause repeated saves.
    func fillMissingTitle(_ title: String, for url: URL) {
        guard let record = BrowserRecord(url: url, title: title), !record.title.isEmpty,
              historyURLs.contains(record.url),
              let index = history.firstIndex(where: { $0.url == record.url && $0.title.isEmpty }) else { return }
        history[index] = record
        saveHistory()
    }

    func visited(url: URL, title: String) {
        guard let record = BrowserRecord(url: url, title: title) else { return }
        if !historyURLs.insert(record.url).inserted {
            history.removeAll { $0.url == record.url }
        }
        history.insert(record, at: 0)
        while history.count > Self.historyLimit {
            let evicted = history.removeLast()
            if !history.contains(where: { $0.url == evicted.url }) {
                historyURLs.remove(evicted.url)
            }
        }
        saveHistory()
    }

    func removeBookmark(id: UUID) {
        guard let index = bookmarks.firstIndex(where: { $0.id == id }) else { return }
        let removed = bookmarks.remove(at: index)
        if !bookmarks.contains(where: { $0.url == removed.url }) {
            bookmarkURLs.remove(removed.url)
        }
        saveBookmarks()
    }

    func removeHistoryItem(id: UUID) {
        guard let index = history.firstIndex(where: { $0.id == id }) else { return }
        let removed = history.remove(at: index)
        if !history.contains(where: { $0.url == removed.url }) {
            historyURLs.remove(removed.url)
        }
        saveHistory()
    }

    func clearHistory() {
        guard !history.isEmpty else { return }
        history = []
        historyURLs.removeAll(keepingCapacity: true)
        saveHistory()
    }

    private func saveBookmarks() {
        defaults.set(try? Self.encoder.encode(bookmarks), forKey: "browser.bookmarks")
    }

    private func saveHistory() {
        defaults.set(try? Self.encoder.encode(history), forKey: "browser.history")
    }

    private static func read(_ key: String, defaults: UserDefaults) -> [BrowserRecord] {
        guard let data = defaults.data(forKey: key), let entries = try? Self.decoder.decode([StoredEntry].self, from: data) else { return [] }
        return entries.compactMap(\.record)
    }

    /// Drops an unreadable or unsafe record without discarding the rest of the saved list.
    private struct StoredEntry: Decodable {
        let record: BrowserRecord?
        init(from decoder: Decoder) throws { record = try? BrowserRecord(from: decoder) }
    }
}
