import SwiftUI
import AVKit

struct MultiviewGrid: View {
    let playback: MultiviewPlayback
    let onExit: () -> Void
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize

    var body: some View {
        OpenScreenGlassContainer(spacing: 20) {
            VStack(spacing: 20) {
                if let expanded = playback.expandedTile {
                    Group {
                        tile(expanded, expanded: true)
                            .frame(maxWidth: .infinity, maxHeight: .infinity)
                            .accessibilitySortPriority(2)
                        transportBar {
                            Button("Return to grid", systemImage: "rectangle.grid.2x2") { playback.restoreGrid() }
                                .accessibilityHint("Shows all multiview streams")
                                .accessibilitySortPriority(6)
                            if playback.tiles.count > 1 {
                                Button("Next Stream", systemImage: "arrow.right.circle") { playback.cycleExpanded() }
                                    .accessibilityHint("Switches fullscreen view to the next multiview stream")
                                    .accessibilitySortPriority(5)
                            }
                            transportControls
                        }
                        .accessibilitySortPriority(1)
                    }
                    // Back returns to the grid. In the grid it keeps the system behaviour.
                    .onExitCommand { playback.restoreGrid() }
                } else {
                    GeometryReader { geometry in
                        let rows = playback.tiles.count > 2 ? 2 : 1
                        let columns = playback.tiles.count > 1 ? 2 : 1
                        let gutter: CGFloat = 20
                        let rowHeight = max(0, (geometry.size.height - CGFloat(rows - 1) * gutter) / CGFloat(rows))
                        LazyVGrid(
                            columns: Array(repeating: GridItem(.flexible(), spacing: gutter), count: columns),
                            spacing: gutter
                        ) {
                            ForEach(playback.tiles) { item in
                                tile(item, expanded: false)
                                    .frame(height: rowHeight)
                            }
                        }
                    }
                    .focusSection()
                    .accessibilitySortPriority(2)
                    transportBar {
                        transportControls
                    }
                    .accessibilitySortPriority(1)
                }
            }
            .onPlayPauseCommand { togglePlayPause() }
        }
    }

    private func togglePlayPause() {
        let allPaused = playback.tiles.allSatisfy { $0.player.timeControlStatus == .paused }
        if playback.isUserPaused || allPaused {
            playback.play()
        } else {
            playback.pause()
        }
    }

    private func transportBar<Content: View>(@ViewBuilder content: () -> Content) -> some View {
        HStack(spacing: 20) {
            content()
        }
        .padding(.horizontal, 24)
        .padding(.vertical, 12)
        .openScreenGlassSurface(in: Capsule(), includeLegacyRim: true)
        .frame(maxWidth: .infinity)
        .focusSection()
    }

    @ViewBuilder
    private var transportControls: some View {
        if playback.tiles.count > 1 {
            Button("Cycle Audio", systemImage: "speaker.wave.2") { playback.cycleAudio() }
                .accessibilityHint("Moves audio focus to the next multiview stream")
                .accessibilitySortPriority(4)
        }
        Button("Play all", systemImage: "play.fill") { playback.play() }
            .accessibilityHint("Plays all multiview streams")
            .accessibilitySortPriority(3)
        Button("Pause all", systemImage: "pause.fill") { playback.pause() }
            .accessibilityHint("Pauses all multiview streams")
            .accessibilitySortPriority(2)
        Button("Exit Multiview", systemImage: "xmark") { onExit() }
            .accessibilityHint("Exits multiview and returns to standard playback")
            .accessibilitySortPriority(1)
    }

    private func tile(_ tile: MultiviewTile, expanded: Bool) -> some View {
        let isAudioSelected = playback.audioFocusID == tile.id
        let streamNumber = (playback.tileIndex(of: tile.id) ?? 0) + 1
        let streamCount = playback.tiles.count
        let shape = RoundedRectangle(cornerRadius: expanded ? 24 : 20, style: .continuous)
        return ZStack(alignment: .bottomLeading) {
            MultiviewVideoSurface(player: tile.player)
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                .background(Color.black)
                .clipShape(shape)
                .overlay {
                    shape.strokeBorder(
                        isAudioSelected ? Color.white.opacity(0.92) : Color.white.opacity(0.16),
                        lineWidth: isAudioSelected ? 3.5 : 1.25
                    )
                }
                .shadow(color: isAudioSelected ? Color.white.opacity(0.16) : .clear, radius: 14)

            if expanded && streamCount > 1 {
                VStack {
                    HStack {
                        Spacer()
                        HStack(spacing: 8) {
                            Image(systemName: isAudioSelected ? "speaker.wave.2.fill" : "rectangle.inset.filled")
                                .font(.caption.weight(.semibold))
                                .foregroundStyle(isAudioSelected ? Color.accentColor : Color.secondary)
                                .accessibilityHidden(true)
                            Text("Stream \(streamNumber) of \(streamCount)")
                                .font(.caption.weight(.semibold).monospacedDigit())
                                .foregroundStyle(.primary)
                        }
                        .padding(.horizontal, 16)
                        .padding(.vertical, 8)
                        .openScreenGlassSurface(in: Capsule(), includeLegacyRim: true)
                        .allowsHitTesting(false)
                    }
                    Spacer()
                }
                .padding(18)
            }

            Menu {
                Button(isAudioSelected ? "Audio selected" : "Listen", systemImage: isAudioSelected ? "speaker.wave.2.fill" : "speaker.wave.2") {
                    playback.focusAudio(tile.id)
                }
                .accessibilityLabel("Listen to \(tile.title)")
                Button("Fullscreen", systemImage: "arrow.up.left.and.arrow.down.right") { playback.expand(tile.id) }
                Button("Retry", systemImage: "arrow.clockwise") { playback.retry(tile.id) }
                Button("Remove", systemImage: "trash", role: .destructive) { playback.remove(tile.id) }
            } label: {
                TimelineView(.periodic(from: .now, by: 1)) { _ in
                    let status = ReceiverPlaybackStatus.observe(tile.player)
                    MultiviewTileHUD(
                        streamNumber: streamNumber,
                        title: tile.title,
                        subtitleText: Self.tileSubtitle(for: status),
                        phase: status.phase,
                        isAudioSelected: isAudioSelected,
                        isAccessibilitySize: dynamicTypeSize.isAccessibilitySize,
                        accessibilityLabelText: "\(tile.title), \(status.message ?? status.phase), \(isAudioSelected ? "Audio selected" : "Audio muted")"
                    )
                    .equatable()
                }
            }
            .accessibilityIdentifier("multiviewMenu-\(tile.id.uuidString)")
            .accessibilityHint("Opens playback options for \(tile.title)")
            .padding(18)
        }
    }

    private static func tileSubtitle(for status: ReceiverStatus) -> String {
        if let message = status.message { return message }
        if status.duration == nil && status.phase == ReceiverPhase.playing.rawValue {
            return "Live"
        }
        if let duration = status.duration, duration.isFinite, duration > 0, status.position > 0 {
            return "\(status.phase) · \(compactClock(status.position))"
        }
        return status.phase
    }

    private static func compactClock(_ seconds: Double) -> String {
        guard seconds.isFinite, seconds > 0 else { return "0:00" }
        let total = Int(seconds.rounded(.down))
        let hours = total / 3600
        let minutes = (total % 3600) / 60
        let secs = total % 60
        let secText = secs < 10 ? "0\(secs)" : "\(secs)"
        if hours > 0 {
            let minText = minutes < 10 ? "0\(minutes)" : "\(minutes)"
            return "\(hours):\(minText):\(secText)"
        }
        return "\(minutes):\(secText)"
    }
}

private struct MultiviewTileHUD: View, Equatable {
    let streamNumber: Int
    let title: String
    let subtitleText: String
    let phase: String
    let isAudioSelected: Bool
    let isAccessibilitySize: Bool
    let accessibilityLabelText: String

    var body: some View {
        HStack(spacing: 12) {
            Text("\(streamNumber)")
                .font(.caption.weight(.bold).monospacedDigit())
                .foregroundStyle(isAudioSelected ? Color.white : Color.primary)
                .frame(width: 26, height: 26)
                .background(
                    isAudioSelected ? Color.accentColor : Color.white.opacity(0.14),
                    in: Circle()
                )
                .accessibilityHidden(true)
            Image(systemName: isAudioSelected ? "speaker.wave.2.fill" : "speaker.slash.fill")
                .foregroundStyle(isAudioSelected ? Color.accentColor : Color.secondary)
                .accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 2) {
                Text(title)
                    .font(.headline)
                    .lineLimit(isAccessibilitySize ? nil : 1)
                HStack(spacing: 6) {
                    Circle()
                        .fill(Self.phaseIndicatorColor(for: phase))
                        .frame(width: 7, height: 7)
                        .accessibilityHidden(true)
                    Text(subtitleText)
                        .font(.caption.monospacedDigit())
                        .foregroundStyle(.secondary)
                        .lineLimit(isAccessibilitySize ? nil : 1)
                }
            }
        }
        .padding(.horizontal, 18)
        .padding(.vertical, 10)
        .openScreenGlassSurface(
            in: RoundedRectangle(cornerRadius: 16, style: .continuous),
            tint: isAudioSelected ? Color.accentColor.opacity(0.28) : nil,
            includeLegacyRim: true
        )
        .accessibilityLabel(accessibilityLabelText)
    }

    private static func phaseIndicatorColor(for phase: String) -> Color {
        switch ReceiverPhase(rawValue: phase) {
        case .playing: .green
        case .loading, .buffering: .orange
        case .failed: .red
        default: .secondary
        }
    }
}
