import SwiftUI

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

    private var trimmedQuery: String { searchText.trimmingCharacters(in: .whitespacesAndNewlines) }
    private var filteredBookmarks: [BrowserRecord] { BrowserLibrary.filter(library.bookmarks, matching: trimmedQuery) }
    private var filteredHistory: [BrowserRecord] { BrowserLibrary.filter(library.history, matching: trimmedQuery) }

    var body: some View {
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

                if !trimmedQuery.isEmpty && filteredBookmarks.isEmpty && filteredHistory.isEmpty {
                    ContentUnavailableView.search(text: trimmedQuery)
                } else {
                    Section("Bookmarks") {
                        if filteredBookmarks.isEmpty {
                            Text(trimmedQuery.isEmpty ? "No bookmarks yet" : "No matching bookmarks")
                                .foregroundStyle(.secondary)
                        } else {
                            ForEach(filteredBookmarks) { record in
                                recordRow(record, icon: "bookmark.fill", tint: .blue)
                                    .swipeActions(edge: .trailing, allowsFullSwipe: true) {
                                        Button("Delete", systemImage: "trash", role: .destructive) {
                                            library.removeBookmark(id: record.id)
                                        }
                                        .accessibilityLabel("Delete bookmark \(record.displayTitle)")
                                    }
                            }
                        }
                    }

                    Section("History") {
                        if !filteredHistory.isEmpty {
                            if trimmedQuery.isEmpty {
                                Button("Clear History", systemImage: "trash", role: .destructive) { confirmClearHistory = true }
                                    .accessibilityHint("Asks before deleting all browsing history")
                            }
                            ForEach(filteredHistory) { record in
                                recordRow(record, icon: "clock", tint: .secondary)
                                    .swipeActions(edge: .leading, allowsFullSwipe: true) {
                                        if !library.isBookmarked(url: record.url) {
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
                            Text(trimmedQuery.isEmpty ? "No recent history" : "No matching history")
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

    private func recordRow(_ record: BrowserRecord, icon: String, tint: Color) -> some View {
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
                        .lineLimit(dynamicTypeSize.isAccessibilitySize ? nil : 1)
                        .fixedSize(horizontal: false, vertical: true)
                    if let host = record.displayHost {
                        Text(host)
                            .font(.caption)
                            .foregroundStyle(.secondary)
                            .lineLimit(dynamicTypeSize.isAccessibilitySize ? nil : 1)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                }
            }
        }
        .accessibilityElement(children: .combine)
        .accessibilityHint("Opens this page in the browser")
    }
}
