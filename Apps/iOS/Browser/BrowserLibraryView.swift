import SwiftUI

struct BrowserLibraryView: View {
    let library: BrowserLibrary
    let canBookmark: Bool
    let onBookmark: () -> Void
    let onOpen: (URL) -> Void
    @Environment(\.dismiss) private var dismiss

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
                } footer: {
                    Text("Saved addresses omit query strings and fragments to protect session tokens. Private pages are never saved.")
                }

                Section("Bookmarks") {
                    if library.bookmarks.isEmpty {
                        Text("No bookmarks yet")
                            .foregroundStyle(.secondary)
                    } else {
                        ForEach(library.bookmarks) { record in
                            recordRow(record, icon: "bookmark.fill", tint: .blue)
                                .swipeActions(edge: .trailing, allowsFullSwipe: true) {
                                    Button("Delete", systemImage: "trash", role: .destructive) {
                                        library.removeBookmark(id: record.id)
                                    }
                                    .accessibilityLabel("Delete bookmark \(displayTitle(for: record))")
                                }
                        }
                    }
                }

                Section("History") {
                    if !library.history.isEmpty {
                        Button("Clear History", systemImage: "trash", role: .destructive, action: library.clearHistory)
                        ForEach(library.history) { record in
                            recordRow(record, icon: "clock", tint: .secondary)
                                .swipeActions(edge: .trailing, allowsFullSwipe: true) {
                                    Button("Delete", systemImage: "trash", role: .destructive) {
                                        library.removeHistoryItem(id: record.id)
                                    }
                                    .accessibilityLabel("Delete history item \(displayTitle(for: record))")
                                }
                        }
                    } else {
                        Text("No recent history")
                            .foregroundStyle(.secondary)
                    }
                }
            }
            .navigationTitle("Library")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button("Done") { dismiss() }.bold()
                }
            }
        }
        .presentationDetents([.medium, .large])
    }

    private func recordRow(_ record: BrowserRecord, icon: String, tint: Color) -> some View {
        Button {
            onOpen(record.url)
        } label: {
            HStack(spacing: 12) {
                Image(systemName: icon)
                    .foregroundStyle(tint)
                    .frame(width: 24)
                    .accessibilityHidden(true)
                VStack(alignment: .leading, spacing: 2) {
                    Text(displayTitle(for: record))
                        .font(.body)
                        .foregroundStyle(.primary)
                        .lineLimit(1)
                    if let host = record.url.host {
                        Text(host)
                            .font(.caption)
                            .foregroundStyle(.secondary)
                            .lineLimit(1)
                    }
                }
            }
        }
    }

    private func displayTitle(for record: BrowserRecord) -> String {
        record.title.isEmpty ? (record.url.host ?? "Website") : record.title
    }
}
