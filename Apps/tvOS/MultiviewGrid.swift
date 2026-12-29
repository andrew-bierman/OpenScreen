import SwiftUI
import AVKit

struct MultiviewGrid: View {
    let playback: MultiviewPlayback
    let onExit: () -> Void
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize

    var body: some View {
        VStack(spacing: 20) {
            if let expanded = playback.tiles.first(where: { $0.id == playback.expandedTileID }) {
                Group {
                    tile(expanded, expanded: true)
                        .frame(maxWidth: .infinity, maxHeight: .infinity)
                    transportBar {
                        Button("Return to grid", systemImage: "rectangle.grid.2x2") { playback.restoreGrid() }
                            .accessibilityHint("Shows all multiview streams")
                        transportControls
                    }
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
                transportBar {
                    transportControls
                }
            }
        }
    }

    private func transportBar<Content: View>(@ViewBuilder content: () -> Content) -> some View {
        HStack(spacing: 20) {
            content()
        }
        .padding(.horizontal, 24)
        .padding(.vertical, 12)
        .openScreenGlassSurface(in: Capsule())
        .frame(maxWidth: .infinity)
        .focusSection()
    }

    @ViewBuilder
    private var transportControls: some View {
        if playback.tiles.count > 1 {
            Button("Cycle Audio", systemImage: "speaker.wave.2") { playback.cycleAudio() }
        }
        Button("Play all", systemImage: "play.fill") { playback.play() }
            .accessibilityHint("Plays all multiview streams")
        Button("Pause all", systemImage: "pause.fill") { playback.pause() }
            .accessibilityHint("Pauses all multiview streams")
        Button("Exit Multiview", systemImage: "xmark") { onExit() }
            .accessibilityHint("Exits multiview and returns to standard playback")
    }

    private func tile(_ tile: MultiviewTile, expanded: Bool) -> some View {
        let isAudioSelected = playback.audioFocusID == tile.id
        let shape = RoundedRectangle(cornerRadius: expanded ? 24 : 20)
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
                    HStack(spacing: 12) {
                        Image(systemName: isAudioSelected ? "speaker.wave.2.fill" : "speaker.slash.fill")
                            .foregroundStyle(isAudioSelected ? Color.accentColor : Color.secondary)
                            .accessibilityHidden(true)
                        VStack(alignment: .leading, spacing: 2) {
                            Text(tile.title)
                                .font(.headline)
                                .lineLimit(dynamicTypeSize.isAccessibilitySize ? nil : 1)
                            Text(status.message ?? status.phase)
                                .font(.caption)
                                .foregroundStyle(.secondary)
                                .lineLimit(dynamicTypeSize.isAccessibilitySize ? nil : 1)
                        }
                    }
                    .padding(.horizontal, 18)
                    .padding(.vertical, 10)
                    .openScreenGlassSurface(
                        in: RoundedRectangle(cornerRadius: 16, style: .continuous),
                        includeLegacyRim: true
                    )
                    .accessibilityLabel("\(tile.title), \(status.message ?? status.phase), \(isAudioSelected ? "Audio selected" : "Audio muted")")
                }
            }
            .accessibilityIdentifier("multiviewMenu-\(tile.id.uuidString)")
            .accessibilityHint("Opens playback options for \(tile.title)")
            .padding(18)
        }
    }
}
