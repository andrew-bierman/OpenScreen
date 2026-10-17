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
                    Button("Bookmark Current Page", systemImage: "bookmark", action: onBookmark).disabled(!canBookmark)
                    Text("Saved addresses omit query strings and fragments to protect session tokens. Private pages are never saved.").font(.callout).foregroundStyle(.secondary)
                }
                Section("Bookmarks") {
                    ForEach(library.bookmarks) { record in Button(record.title.isEmpty ? record.url.host ?? "Website" : record.title) { onOpen(record.url) } }
                }
                Section("History") {
                    Button("Clear History", role: .destructive, action: library.clearHistory)
                    ForEach(library.history) { record in Button(record.title.isEmpty ? record.url.host ?? "Website" : record.title) { onOpen(record.url) } }
                }
            }
            .navigationTitle("Library")
            .toolbar { Button("Done") { dismiss() } }
        }
    }
}
