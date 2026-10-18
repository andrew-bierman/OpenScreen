import SwiftUI
import AVKit

struct MultiviewGrid: View {
    let playback: MultiviewPlayback
    let onExit: () -> Void
    var body: some View {
        VStack {
            if let expanded = playback.tiles.first(where: { $0.id == playback.expandedTileID }) {
                tile(expanded)
                Button("Return to grid") { playback.restoreGrid() }
            } else {
                GeometryReader { geometry in
                    let rows = playback.tiles.count > 2 ? 2 : 1
                    let rowHeight = max(0, (geometry.size.height - Double(rows - 1) * 16) / Double(rows))
                    LazyVGrid(columns: Array(repeating: GridItem(.flexible()), count: playback.tiles.count > 1 ? 2 : 1), spacing: 16) {
                        ForEach(playback.tiles) { tile($0).frame(height: rowHeight) }
                    }
                }
            }
            HStack {
                Button("Play all") { playback.play() }
                Button("Pause all") { playback.pause() }
                Button("Exit Multiview", action: onExit)
            }
        }
    }
    private func tile(_ tile: MultiviewTile) -> some View {
        VStack {
            MultiviewVideoSurface(player: tile.player)
                .frame(maxWidth: .infinity, maxHeight: .infinity)
            Menu {
                Button(playback.audioFocusID == tile.id ? "Audio selected" : "Listen") { playback.focusAudio(tile.id) }
                    .accessibilityLabel("Listen to \(tile.title)")
                Button("Fullscreen") { playback.expand(tile.id) }
                Button("Retry") { playback.retry(tile.id) }
                Button("Remove", role: .destructive) { playback.remove(tile.id) }
            } label: {
                TimelineView(.periodic(from: .now, by: 1)) { _ in
                    let status = ReceiverPlaybackStatus.observe(tile.player)
                    Label {
                        VStack {
                            Text(tile.title).font(.headline).lineLimit(1)
                            Text(status.message ?? status.phase).font(.caption).lineLimit(1)
                        }
                    } icon: {
                        Image(systemName: playback.audioFocusID == tile.id ? "speaker.wave.2.fill" : "speaker.slash")
                    }
                    .accessibilityLabel("\(tile.title), \(status.message ?? status.phase), \(playback.audioFocusID == tile.id ? "Audio selected" : "Audio muted")")
                }
            }
            .accessibilityIdentifier("multiviewMenu-\(tile.id.uuidString)")
        }
    }
}
