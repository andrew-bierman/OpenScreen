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

    private var isFiltered: Bool {
        kindFilter != .all || !searchText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
    }

    private func streamsSectionTitle(filteredCount: Int, totalCount: Int) -> String {
        if isFiltered {
            return "Available Streams (\(filteredCount) of \(totalCount))"
        }
        return "Available Streams (\(totalCount))"
    }

    var body: some View {
        let allCandidates = tab.candidates
        let filters = MediaCandidateFilter.availableFilters(for: allCandidates)
        let candidates = MediaCandidateFilter.apply(
            to: allCandidates,
            query: searchText,
            kind: kindFilter,
            sort: sortOrder
        )
        let unqueuedCandidates = candidates.filter { !isQueued($0) }
        let isAccessibilitySize = dynamicTypeSize.isAccessibilitySize

        NavigationStack {
            List {
                if allCandidates.isEmpty {
                    Section {
                        ContentUnavailableView(
                            "No sources yet",
                            systemImage: "play.rectangle",
                            description: Text("Start the page's video. Browser-local and encrypted players cannot be exported.")
                        )
                    }
                } else {
                    if allCandidates.count > 1 && filters.count > 2 {
                        Section {
                            filterChipsBar(filters: filters)
                        }
                        .listRowInsets(EdgeInsets(top: 6, leading: 16, bottom: 6, trailing: 16))
                        .listRowBackground(Color.clear)
                    }

                    if candidates.isEmpty {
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
                        Section {
                            ForEach(candidates) { candidate in
                                BrowserMediaCandidateRow(
                                    candidate: candidate,
                                    isQueued: isQueued(candidate),
                                    isAccessibilitySize: isAccessibilitySize,
                                    badgeIconSize: badgeIconSize,
                                    onPlay: onPlay,
                                    onEnqueue: onEnqueue
                                )
                                .equatable()
                            }
                        } header: {
                            HStack {
                                Text(streamsSectionTitle(filteredCount: candidates.count, totalCount: allCandidates.count))
                                Spacer()
                                if unqueuedCandidates.count >= 2 {
                                    Button("Queue All (\(unqueuedCandidates.count))") {
                                        for candidate in unqueuedCandidates {
                                            onEnqueue(candidate)
                                        }
                                        AccessibilityNotification.Announcement(
                                            "Added \(unqueuedCandidates.count) streams to the queue"
                                        ).post()
                                    }
                                    .font(.caption.weight(.semibold))
                                    .textCase(nil)
                                    .accessibilityIdentifier("queueAllStreamsButton")
                                    .accessibilityHint("Adds all \(unqueuedCandidates.count) matching streams to the playback queue")
                                }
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
                if allCandidates.count > 1 {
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
            .onChange(of: filters) { _, updated in
                if !updated.contains(kindFilter) {
                    kindFilter = .all
                }
            }
        }
        .presentationDetents([.medium, .large])
    }

    private func filterChipsBar(filters: [MediaKindFilter]) -> some View {
        ScrollView(.horizontal, showsIndicators: false) {
            OpenScreenGlassContainer(spacing: 8) {
                HStack(spacing: 8) {
                    ForEach(filters) { filter in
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

    private func filterChipLabel(_ filter: MediaKindFilter, isSelected: Bool) -> some View {
        Text(filter.displayName)
            .font(.caption.weight(.semibold))
            .padding(.horizontal, 12)
            .padding(.vertical, 6)
            .foregroundStyle(isSelected ? Color.white : Color.primary)
            .openScreenGlassSurface(
                in: Capsule(),
                tint: isSelected ? .accentColor : nil,
                interactive: true
            )
    }
}

private struct BrowserMediaCandidateRow: View, Equatable {
    let candidate: MediaCandidate
    let isQueued: Bool
    let isAccessibilitySize: Bool
    let badgeIconSize: CGFloat
    let onPlay: (MediaCandidate) -> Void
    let onEnqueue: (MediaCandidate) -> Void

    nonisolated static func == (lhs: Self, rhs: Self) -> Bool {
        lhs.candidate == rhs.candidate
            && lhs.isQueued == rhs.isQueued
            && lhs.isAccessibilitySize == rhs.isAccessibilitySize
            && lhs.badgeIconSize == rhs.badgeIconSize
    }

    var body: some View {
        let title = candidate.title.isEmpty ? "Video" : candidate.title
        let routing = CastDestinationRouter.route(candidate: candidate)
        VStack(alignment: .leading, spacing: 10) {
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
                            .lineLimit(isAccessibilitySize ? nil : 2)
                            .fixedSize(horizontal: false, vertical: true)
                        ViewThatFits(in: .horizontal) {
                            HStack(spacing: 6) {
                                qualityBadge
                                if !candidate.subtitles.isEmpty {
                                    captionsBadge(count: candidate.subtitles.count)
                                }
                                Text(candidate.source)
                                    .font(.caption)
                                    .foregroundStyle(.secondary)
                            }
                            VStack(alignment: .leading, spacing: 4) {
                                HStack(spacing: 6) {
                                    qualityBadge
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
                    .lineLimit(isAccessibilitySize ? nil : 2)
                    .fixedSize(horizontal: false, vertical: true)
                if candidate.kind == .dash {
                    Label("DASH requires a compatible receiver; Apple playback does not support this source.", systemImage: "info.circle")
                        .font(.caption)
                        .foregroundStyle(.orange)
                        .fixedSize(horizontal: false, vertical: true)
                }
                if let best = routing.recommended {
                    Label(routing.conciseSummary, systemImage: best.destination.kind.systemImage)
                        .font(.caption)
                        .foregroundStyle(candidate.isPrivate ? .purple : .secondary)
                        .lineLimit(isAccessibilitySize ? nil : 2)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
            .accessibilityElement(children: .ignore)
            .accessibilityLabel(summaryLabel(title: title, routingSummary: routing.conciseSummary))

            ViewThatFits(in: .horizontal) {
                HStack(spacing: 10) {
                    playButton(title: title)
                    enqueueButton(title: title)
                }
                VStack(alignment: .leading, spacing: 8) {
                    playButton(title: title)
                        .frame(maxWidth: .infinity, alignment: .leading)
                    enqueueButton(title: title)
                        .frame(maxWidth: .infinity, alignment: .leading)
                }
            }
            .padding(.top, 2)
        }
        .padding(.vertical, 6)
    }

    private var qualityBadge: some View {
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

    private func playButton(title: String) -> some View {
        Button("Play", systemImage: "play.fill") { onPlay(candidate) }
            .buttonStyle(.borderedProminent)
            .controlSize(.regular)
            .accessibilityIdentifier("Play")
            .accessibilityLabel("Play \(title)")
            .accessibilityHint("Starts playing this video")
    }

    private func enqueueButton(title: String) -> some View {
        Button(isQueued ? "In Queue" : "Add to Queue", systemImage: isQueued ? "checkmark" : "text.badge.plus") {
            onEnqueue(candidate)
            AccessibilityNotification.Announcement("\(title) is in the queue").post()
        }
        .buttonStyle(.bordered)
        .controlSize(.regular)
        .disabled(isQueued)
        .accessibilityIdentifier(isQueued ? "In Queue" : "Add to Queue")
        .accessibilityLabel(isQueued ? "\(title), In Queue" : "Add \(title) to Queue")
        .accessibilityHint(isQueued ? "" : "Adds this video to the playback queue")
    }

    private func summaryLabel(title: String, routingSummary: String) -> String {
        var parts = [title, candidate.qualityLabel]
        if !candidate.subtitles.isEmpty {
            parts.append(candidate.subtitles.count == 1 ? "1 subtitle track" : "\(candidate.subtitles.count) subtitle tracks")
        }
        parts.append(candidate.source)
        parts.append(candidate.safeDescription)
        if candidate.kind == .dash {
            parts.append("DASH requires a compatible receiver; Apple playback does not support this source.")
        }
        parts.append(routingSummary)
        return parts.filter { !$0.isEmpty }.joined(separator: ", ")
    }
}
