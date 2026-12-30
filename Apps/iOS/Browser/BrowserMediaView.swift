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
    @State private var searchText = ""
    @State private var kindFilter: MediaKindFilter = .all
    @State private var sortOrder: MediaSortOrder = .detected

    private var availableFilters: [MediaKindFilter] {
        MediaCandidateFilter.availableFilters(for: tab.candidates)
    }

    private var filteredCandidates: [MediaCandidate] {
        MediaCandidateFilter.apply(
            to: tab.candidates,
            query: searchText,
            kind: kindFilter,
            sort: sortOrder
        )
    }

    private var isFiltered: Bool {
        kindFilter != .all || !searchText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
    }

    private var streamsSectionTitle: String {
        if isFiltered {
            return "Available Streams (\(filteredCandidates.count) of \(tab.candidates.count))"
        }
        return "Available Streams (\(tab.candidates.count))"
    }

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
                    if tab.candidates.count > 1 && availableFilters.count > 2 {
                        Section {
                            filterChipsBar
                        }
                        .listRowInsets(EdgeInsets(top: 6, leading: 16, bottom: 6, trailing: 16))
                        .listRowBackground(Color.clear)
                    }

                    if filteredCandidates.isEmpty {
                        Section {
                            let trimmed = searchText.trimmingCharacters(in: .whitespacesAndNewlines)
                            if !trimmed.isEmpty {
                                ContentUnavailableView.search(text: trimmed)
                            } else {
                                ContentUnavailableView {
                                    Label("No Matching Streams", systemImage: "line.3.horizontal.decrease.circle")
                                } description: {
                                    Text("No \(kindFilter.displayName) streams were detected on this page.")
                                } actions: {
                                    Button("Show All Streams") {
                                        kindFilter = .all
                                    }
                                    .buttonStyle(.borderedProminent)
                                }
                            }
                        }
                    } else {
                        Section(streamsSectionTitle) {
                            ForEach(filteredCandidates) { candidate in
                                candidateRow(candidate)
                            }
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
            .searchable(
                text: $searchText,
                placement: .navigationBarDrawer(displayMode: .automatic),
                prompt: "Search streams"
            )
            .navigationTitle("Detected Media")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                if tab.candidates.count > 1 {
                    ToolbarItem(placement: .topBarLeading) {
                        Menu {
                            Picker("Sort Streams", selection: $sortOrder) {
                                ForEach(MediaSortOrder.allCases) { order in
                                    Text(order.displayName).tag(order)
                                }
                            }
                        } label: {
                            Label("Sort", systemImage: sortOrder == .highestQuality ? "arrow.up.arrow.down.circle.fill" : "arrow.up.arrow.down.circle")
                        }
                        .accessibilityLabel("Sort streams")
                        .accessibilityValue(sortOrder.displayName)
                        .accessibilityHint("Changes the order of detected streams")
                    }
                }
                ToolbarItem(placement: .confirmationAction) {
                    DoneToolbarButton { onClose() }
                        .accessibilityHint("Closes Detected Media")
                }
            }
            .onChange(of: availableFilters) { _, updated in
                if !updated.contains(kindFilter) {
                    kindFilter = .all
                }
            }
        }
        .presentationDetents([.medium, .large])
    }

    private var filterChipsBar: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            OpenScreenGlassContainer(spacing: 8) {
                HStack(spacing: 8) {
                    ForEach(availableFilters) { filter in
                        let isSelected = kindFilter == filter
                        Button {
                            kindFilter = filter
                        } label: {
                            filterChipLabel(filter, isSelected: isSelected)
                        }
                        .buttonStyle(.plain)
                        .accessibilityAddTraits(isSelected ? .isSelected : [])
                        .accessibilityHint("Shows \(filter == .all ? "all detected" : filter.displayName) streams")
                    }
                }
            }
        }
    }

    @ViewBuilder
    private func filterChipLabel(_ filter: MediaKindFilter, isSelected: Bool) -> some View {
        let base = Text(filter.displayName)
            .font(.caption.weight(.semibold))
            .padding(.horizontal, 12)
            .padding(.vertical, 6)
        if #available(iOS 26.0, *) {
            base
                .foregroundStyle(isSelected ? Color.white : Color.primary)
                .glassEffect(isSelected ? .regular.tint(.accentColor) : .regular, in: Capsule())
        } else {
            base
                .background(Color.accentColor.opacity(isSelected ? 1 : 0.14), in: Capsule())
                .foregroundStyle(isSelected ? .white : Color.accentColor)
        }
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
                                if !candidate.subtitles.isEmpty {
                                    captionsBadge(count: candidate.subtitles.count)
                                }
                                Text(candidate.source)
                                    .font(.caption)
                                    .foregroundStyle(.secondary)
                            }
                            VStack(alignment: .leading, spacing: 4) {
                                HStack(spacing: 6) {
                                    qualityBadge(for: candidate)
                                    if !candidate.subtitles.isEmpty {
                                        captionsBadge(count: candidate.subtitles.count)
                                    }
                                }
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

    private func captionsBadge(count: Int) -> some View {
        Label("\(count)", systemImage: "captions.bubble.fill")
            .font(.caption.weight(.semibold))
            .padding(.horizontal, 7)
            .padding(.vertical, 3)
            .background(Color.secondary.opacity(0.14), in: Capsule())
            .foregroundStyle(.secondary)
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
        var parts = [title, candidate.qualityLabel]
        if !candidate.subtitles.isEmpty {
            parts.append(candidate.subtitles.count == 1 ? "1 subtitle track" : "\(candidate.subtitles.count) subtitle tracks")
        }
        parts.append(candidate.source)
        parts.append(candidate.safeDescription)
        if candidate.kind == .dash {
            parts.append("DASH requires a compatible receiver; Apple playback does not support this source.")
        }
        return parts.filter { !$0.isEmpty }.joined(separator: ", ")
    }
}
