import Foundation
import Observation

@MainActor @Observable
final class BrowserLibrary {
    private(set) var bookmarks: [BrowserRecord] = []
    private(set) var history: [BrowserRecord] = []
    private let defaults: UserDefaults
    /// Bookmarks have no limit: the person chose to keep each one.
    private static let historyLimit = 200

    init(defaults: UserDefaults = .standard) {
        self.defaults = defaults
        bookmarks = Self.read("browser.bookmarks", defaults: defaults)
        history = Array(Self.read("browser.history", defaults: defaults).prefix(Self.historyLimit))
    }

    func bookmark(_ tab: BrowserTab) {
        guard !tab.isPrivate, let url = tab.webView.url else { return }
        let fallbackTitle = tab.title == "New Tab" ? nil : tab.title
        let resolvedTitle = tab.pageTitle ?? fallbackTitle ?? url.host ?? "Website"
        bookmark(url: url, title: resolvedTitle)
    }

    func bookmark(url: URL, title: String) {
        guard let record = BrowserRecord(url: url, title: title) else { return }
        bookmarks.removeAll { $0.url == record.url }
        bookmarks.insert(record, at: 0)
        save()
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
              let index = history.firstIndex(where: { $0.url == record.url && $0.title.isEmpty }) else { return }
        history[index] = record
        save()
    }

    func visited(url: URL, title: String) {
        guard let record = BrowserRecord(url: url, title: title) else { return }
        history.removeAll { $0.url == record.url }
        history.insert(record, at: 0)
        history = Array(history.prefix(Self.historyLimit))
        save()
    }

    func removeBookmark(id: UUID) {
        let count = bookmarks.count
        bookmarks.removeAll { $0.id == id }
        if bookmarks.count != count { save() }
    }

    func removeHistoryItem(id: UUID) {
        let count = history.count
        history.removeAll { $0.id == id }
        if history.count != count { save() }
    }

    func clearHistory() { history = []; save() }

    private func save() {
        defaults.set(try? JSONEncoder().encode(bookmarks), forKey: "browser.bookmarks")
        defaults.set(try? JSONEncoder().encode(history), forKey: "browser.history")
    }

    private static func read(_ key: String, defaults: UserDefaults) -> [BrowserRecord] {
        guard let data = defaults.data(forKey: key), let entries = try? JSONDecoder().decode([StoredEntry].self, from: data) else { return [] }
        return entries.compactMap(\.record)
    }

    /// Drops an unreadable or unsafe record without discarding the rest of the saved list.
    private struct StoredEntry: Decodable {
        let record: BrowserRecord?
        init(from decoder: Decoder) throws { record = try? BrowserRecord(from: decoder) }
    }
}
