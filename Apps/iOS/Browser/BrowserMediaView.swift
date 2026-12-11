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
                if tab.candidates.isEmpty {
                    Section {
                        ContentUnavailableView(
                            "No sources yet",
                            systemImage: "play.rectangle",
                            description: Text("Start the page's video. Browser-local and encrypted players cannot be exported.")
                        )
                    }
                } else {
                    Section("Available Streams (\(tab.candidates.count))") {
                        ForEach(tab.candidates) { candidate in
                            VStack(alignment: .leading, spacing: 10) {
                                HStack(alignment: .top, spacing: 10) {
                                    Image(systemName: candidate.kind == .hls ? "dot.radiowaves.left.and.right" : "film")
                                        .font(.body.weight(.semibold))
                                        .foregroundStyle(.white)
                                        .frame(width: 34, height: 34)
                                        .background(Color.accentColor.gradient, in: RoundedRectangle(cornerRadius: 9))
                                        .accessibilityHidden(true)
                                    VStack(alignment: .leading, spacing: 3) {
                                        Text(candidate.title.isEmpty ? "Video" : candidate.title)
                                            .font(.headline)
                                            .lineLimit(2)
                                        HStack(spacing: 6) {
                                            Text(candidate.qualityLabel)
                                                .font(.caption.weight(.semibold))
                                                .padding(.horizontal, 8)
                                                .padding(.vertical, 3)
                                                .background(Color.accentColor.opacity(0.14), in: Capsule())
                                                .foregroundStyle(.tint)
                                            Text(candidate.source)
                                                .font(.caption)
                                                .foregroundStyle(.secondary)
                                        }
                                    }
                                }
                                Text(candidate.safeDescription)
                                    .font(.caption)
                                    .foregroundStyle(.secondary)
                                    .lineLimit(2)
                                if candidate.kind == .dash {
                                    Label("DASH requires a compatible receiver; Apple playback does not support this source.", systemImage: "info.circle")
                                        .font(.caption)
                                        .foregroundStyle(.orange)
                                }
                                HStack(spacing: 10) {
                                    Button("Play", systemImage: "play.fill") { onPlay(candidate) }
                                        .buttonStyle(.borderedProminent)
                                        .controlSize(.regular)
                                    Button("Add to Queue", systemImage: "text.badge.plus") { onEnqueue(candidate) }
                                        .buttonStyle(.bordered)
                                        .controlSize(.regular)
                                }
                                .padding(.top, 2)
                            }
                            .padding(.vertical, 6)
                        }
                    }
                }
                Section {
                    if let limitation = tab.limitation {
                        Label(limitation, systemImage: "exclamationmark.circle")
                            .font(.callout)
                            .foregroundStyle(.orange)
                    }
                    Text("Sources are discovery hints. TV playback can fail when a stream needs browser cookies, headers, a supported codec or renewed access. No browser credentials are transferred.")
                        .font(.footnote)
                        .foregroundStyle(.secondary)
                }
            }
            .navigationTitle("Detected Media")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button("Done") { dismiss() }.bold()
                }
            }
        }
        .presentationDetents([.medium, .large])
    }
}
