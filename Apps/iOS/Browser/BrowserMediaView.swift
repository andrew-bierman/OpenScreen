import SwiftUI
import CastCore

struct BrowserMediaView: View {
    let tab: BrowserTab
    let onPlay: (MediaCandidate) -> Void
    let onEnqueue: (MediaCandidate) -> Void
    /// Asks the one player queue, so this list never keeps its own idea of what is queued.
    let isQueued: (MediaCandidate) -> Bool
    let onClose: () -> Void
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize
    @ScaledMetric(relativeTo: .headline) private var badgeIconSize: CGFloat = 34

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
                            candidateRow(candidate)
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
                    Button("Done") { onClose() }
                        .bold()
                        .accessibilityHint("Closes Detected Media")
                }
            }
        }
        .presentationDetents([.medium, .large])
    }

    private func candidateRow(_ candidate: MediaCandidate) -> some View {
        let title = candidate.title.isEmpty ? "Video" : candidate.title
        return VStack(alignment: .leading, spacing: 10) {
            VStack(alignment: .leading, spacing: 8) {
                HStack(alignment: .top, spacing: 10) {
                    Image(systemName: candidate.kind == .hls ? "dot.radiowaves.left.and.right" : "film")
                        .font(.body.weight(.semibold))
                        .foregroundStyle(.white)
                        .frame(width: badgeIconSize, height: badgeIconSize)
                        .background(Color.accentColor.gradient, in: RoundedRectangle(cornerRadius: 9))
                        .accessibilityHidden(true)
                    VStack(alignment: .leading, spacing: 4) {
                        Text(title)
                            .font(.headline)
                            .lineLimit(dynamicTypeSize.isAccessibilitySize ? nil : 2)
                            .fixedSize(horizontal: false, vertical: true)
                        ViewThatFits(in: .horizontal) {
                            HStack(spacing: 6) {
                                qualityBadge(for: candidate)
                                Text(candidate.source)
                                    .font(.caption)
                                    .foregroundStyle(.secondary)
                            }
                            VStack(alignment: .leading, spacing: 4) {
                                qualityBadge(for: candidate)
                                Text(candidate.source)
                                    .font(.caption)
                                    .foregroundStyle(.secondary)
                            }
                        }
                    }
                }
                Text(candidate.safeDescription)
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .lineLimit(dynamicTypeSize.isAccessibilitySize ? nil : 2)
                    .fixedSize(horizontal: false, vertical: true)
                if candidate.kind == .dash {
                    Label("DASH requires a compatible receiver; Apple playback does not support this source.", systemImage: "info.circle")
                        .font(.caption)
                        .foregroundStyle(.orange)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
            .accessibilityElement(children: .ignore)
            .accessibilityLabel(candidateSummaryLabel(for: candidate, title: title))

            ViewThatFits(in: .horizontal) {
                HStack(spacing: 10) {
                    playButton(for: candidate, title: title)
                    enqueueButton(for: candidate, title: title)
                }
                VStack(alignment: .leading, spacing: 8) {
                    playButton(for: candidate, title: title)
                        .frame(maxWidth: .infinity, alignment: .leading)
                    enqueueButton(for: candidate, title: title)
                        .frame(maxWidth: .infinity, alignment: .leading)
                }
            }
            .padding(.top, 2)
        }
        .padding(.vertical, 6)
    }

    private func qualityBadge(for candidate: MediaCandidate) -> some View {
        Text(candidate.qualityLabel)
            .font(.caption.weight(.semibold))
            .padding(.horizontal, 8)
            .padding(.vertical, 3)
            .background(Color.accentColor.opacity(0.14), in: Capsule())
            .foregroundStyle(.tint)
    }

    private func playButton(for candidate: MediaCandidate, title: String) -> some View {
        Button("Play", systemImage: "play.fill") { onPlay(candidate) }
            .buttonStyle(.borderedProminent)
            .controlSize(.regular)
            .accessibilityIdentifier("Play")
            .accessibilityLabel("Play \(title)")
            .accessibilityHint("Starts playing this video")
    }

    private func enqueueButton(for candidate: MediaCandidate, title: String) -> some View {
        let queued = isQueued(candidate)
        return Button(queued ? "In Queue" : "Add to Queue", systemImage: queued ? "checkmark" : "text.badge.plus") {
            onEnqueue(candidate)
            AccessibilityNotification.Announcement("\(title) is in the queue").post()
        }
        .buttonStyle(.bordered)
        .controlSize(.regular)
        .disabled(queued)
        .accessibilityIdentifier(queued ? "In Queue" : "Add to Queue")
        .accessibilityLabel(queued ? "\(title), In Queue" : "Add \(title) to Queue")
        .accessibilityHint(queued ? "" : "Adds this video to the playback queue")
    }

    private func candidateSummaryLabel(for candidate: MediaCandidate, title: String) -> String {
        var parts = [title, candidate.qualityLabel, candidate.source, candidate.safeDescription]
        if candidate.kind == .dash {
            parts.append("DASH requires a compatible receiver; Apple playback does not support this source.")
        }
        return parts.filter { !$0.isEmpty }.joined(separator: ", ")
    }
}
