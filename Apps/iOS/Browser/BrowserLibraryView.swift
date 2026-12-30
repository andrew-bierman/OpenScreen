import SwiftUI
#if canImport(UIKit)
import UIKit
#endif

struct BrowserLibraryView: View {
    let library: BrowserLibrary
    let canBookmark: Bool
    let onBookmark: () -> Void
    let onOpen: (URL) -> Void
    let onPlaySample: () -> Void
    let onTrySimulatedTV: () -> Void
    let onClose: () -> Void
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize
    @ScaledMetric(relativeTo: .body) private var iconWidth: CGFloat = 24
    @State private var detent: PresentationDetent = .large
    @State private var confirmClearHistory = false
    @State private var searchText = ""

    var body: some View {
        let query = searchText.trimmingCharacters(in: .whitespacesAndNewlines)
        let bookmarks = BrowserLibrary.filter(library.bookmarks, matching: query)
        let history = BrowserLibrary.filter(library.history, matching: query)
        let isAccessibilitySize = dynamicTypeSize.isAccessibilitySize

        NavigationStack {
            List {
                Section {
                    Button {
                        onBookmark()
                    } label: {
                        Label("Bookmark Current Page", systemImage: "bookmark.fill")
                    }
                    .disabled(!canBookmark)
                    .accessibilityHint("Saves the current page to bookmarks")
                } footer: {
                    Text("Saved addresses omit fragments and query strings to protect session tokens, except video and playlist IDs on YouTube. Private pages are never saved.")
                }

                if !query.isEmpty && bookmarks.isEmpty && history.isEmpty {
                    ContentUnavailableView.search(text: query)
                } else {
                    Section(bookmarks.isEmpty ? "Bookmarks" : "Bookmarks (\(bookmarks.count))") {
                        if bookmarks.isEmpty {
                            Text(query.isEmpty ? "No bookmarks yet" : "No matching bookmarks")
                                .foregroundStyle(.secondary)
                        } else {
                            ForEach(bookmarks) { record in
                                BrowserLibraryRecordRow(
                                    record: record,
                                    icon: "bookmark.fill",
                                    tint: .blue,
                                    iconWidth: iconWidth,
                                    isAccessibilitySize: isAccessibilitySize,
                                    onOpen: onOpen
                                )
                                .equatable()
                                .contextMenu {
                                    Button("Open", systemImage: "safari") { onOpen(record.url) }
                                    Button("Copy Address", systemImage: "doc.on.doc") { copyAddress(record.url) }
                                    Button("Delete Bookmark", systemImage: "trash", role: .destructive) {
                                        library.removeBookmark(id: record.id)
                                    }
                                }
                                .swipeActions(edge: .trailing, allowsFullSwipe: true) {
                                    Button("Delete", systemImage: "trash", role: .destructive) {
                                        library.removeBookmark(id: record.id)
                                    }
                                    .accessibilityLabel("Delete bookmark \(record.displayTitle)")
                                }
                            }
                        }
                    }

                    Section(history.isEmpty ? "History" : "History (\(history.count))") {
                        if !history.isEmpty {
                            if query.isEmpty {
                                Button("Clear History", systemImage: "trash", role: .destructive) { confirmClearHistory = true }
                                    .accessibilityHint("Asks before deleting all browsing history")
                            }
                            ForEach(history) { record in
                                let bookmarked = library.isBookmarked(sanitizedURL: record.url)
                                BrowserLibraryRecordRow(
                                    record: record,
                                    icon: "clock",
                                    tint: .secondary,
                                    iconWidth: iconWidth,
                                    isAccessibilitySize: isAccessibilitySize,
                                    onOpen: onOpen
                                )
                                .equatable()
                                .contextMenu {
                                    Button("Open", systemImage: "safari") { onOpen(record.url) }
                                    Button("Copy Address", systemImage: "doc.on.doc") { copyAddress(record.url) }
                                    if !bookmarked {
                                        Button("Bookmark", systemImage: "bookmark.fill") {
                                            library.bookmark(url: record.url, title: record.displayTitle)
                                        }
                                    }
                                    Button("Delete History Item", systemImage: "trash", role: .destructive) {
                                        library.removeHistoryItem(id: record.id)
                                    }
                                }
                                .swipeActions(edge: .leading, allowsFullSwipe: true) {
                                    if !bookmarked {
                                        Button("Bookmark", systemImage: "bookmark.fill") {
                                            library.bookmark(url: record.url, title: record.displayTitle)
                                        }
                                        .tint(.blue)
                                        .accessibilityLabel("Bookmark \(record.displayTitle)")
                                    }
                                }
                                .swipeActions(edge: .trailing, allowsFullSwipe: true) {
                                    Button("Delete", systemImage: "trash", role: .destructive) {
                                        library.removeHistoryItem(id: record.id)
                                    }
                                    .accessibilityLabel("Delete history item \(record.displayTitle)")
                                }
                            }
                        } else {
                            Text(query.isEmpty ? "No recent history" : "No matching history")
                                .foregroundStyle(.secondary)
                        }
                    }
                }
            }
            .searchable(text: $searchText, prompt: "Search bookmarks and history")
            .navigationTitle("Library")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                // The start page also offers these, but only until a page is open.
                ToolbarItem(placement: .topBarLeading) {
                    Menu("Demo", systemImage: "play.tv") {
                        Button("Play Sample Video", systemImage: "play.circle", action: onPlaySample)
                        Button("Try a Simulated TV", systemImage: "appletv", action: onTrySimulatedTV)
                    }
                }
                ToolbarItem(placement: .confirmationAction) {
                    DoneToolbarButton { onClose() }
                        .accessibilityHint("Closes Library")
                }
            }
        }
        .confirmationDialog("Clear all history?", isPresented: $confirmClearHistory, titleVisibility: .visible) {
            Button("Delete History", role: .destructive, action: library.clearHistory)
            Button("Cancel", role: .cancel) {}
        } message: {
            let count = library.history.count
            Text("This deletes \(count) saved \(count == 1 ? "page" : "pages"). Your bookmarks stay.")
        }
        .presentationDetents([.medium, .large], selection: $detent)
    }

    private func copyAddress(_ url: URL) {
        #if canImport(UIKit)
        UIPasteboard.general.string = url.absoluteString
        #endif
    }
}

private struct BrowserLibraryRecordRow: View, Equatable {
    let record: BrowserRecord
    let icon: String
    let tint: Color
    let iconWidth: CGFloat
    let isAccessibilitySize: Bool
    let onOpen: (URL) -> Void

    nonisolated static func == (lhs: Self, rhs: Self) -> Bool {
        lhs.record.id == rhs.record.id
            && lhs.record.url == rhs.record.url
            && lhs.record.displayTitle == rhs.record.displayTitle
            && lhs.record.displayHost == rhs.record.displayHost
            && lhs.icon == rhs.icon
            && lhs.iconWidth == rhs.iconWidth
            && lhs.isAccessibilitySize == rhs.isAccessibilitySize
    }

    var body: some View {
        Button {
            onOpen(record.url)
        } label: {
            HStack(spacing: 12) {
                Image(systemName: icon)
                    .foregroundStyle(tint)
                    .frame(width: iconWidth)
                    .accessibilityHidden(true)
                VStack(alignment: .leading, spacing: 2) {
                    Text(record.displayTitle)
                        .font(.body)
                        .foregroundStyle(.primary)
                        .lineLimit(isAccessibilitySize ? nil : 1)
                        .fixedSize(horizontal: false, vertical: true)
                    if let host = record.displayHost {
                        Text(host)
                            .font(.caption)
                            .foregroundStyle(.secondary)
                            .lineLimit(isAccessibilitySize ? nil : 1)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                }
            }
        }
        .accessibilityElement(children: .combine)
        .accessibilityHint("Opens this page in the browser")
    }
}
