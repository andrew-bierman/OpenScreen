import SwiftUI
import CastCore

struct BrowserMediaView: View {
    let tab: BrowserTab
    let onPlay: (MediaCandidate) -> Void
    let onEnqueue: (MediaCandidate) -> Void
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        NavigationStack {
            List {
                Section {
                    Text("Sources are discovery hints. TV playback can fail when a stream needs browser cookies, headers, a supported codec or renewed access. No browser credentials are transferred.").font(.callout).foregroundStyle(.secondary)
                    if let limitation = tab.limitation { Text(limitation).font(.callout) }
                }
                if tab.candidates.isEmpty {
                    ContentUnavailableView("No sources yet", systemImage: "play.rectangle", description: Text("Start the page's video. Browser-local and encrypted players cannot be exported."))
                }
                ForEach(tab.candidates) { candidate in
                    VStack(alignment: .leading) {
                        Text(candidate.title.isEmpty ? "Video" : candidate.title).font(.headline)
                        Text("\(candidate.qualityLabel) · \(candidate.source)")
                        Text(candidate.safeDescription).foregroundStyle(.secondary)
                        if candidate.kind == .dash { Text("DASH requires a compatible receiver; Apple playback does not support this source.").font(.callout) }
                        HStack {
                            Button("Play", systemImage: "play") { onPlay(candidate) }
                            Button("Add to Queue", systemImage: "text.badge.plus") { onEnqueue(candidate) }
                        }.buttonStyle(.bordered)
                    }
                }
            }
            .navigationTitle("Detected Media")
            .toolbar { Button("Done") { dismiss() } }
        }
    }
}
