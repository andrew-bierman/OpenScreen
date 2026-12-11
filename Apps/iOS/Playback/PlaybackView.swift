import SwiftUI
import AVKit
import CastCore

struct PlaybackView: View {
    let playback: PlaybackController
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        NavigationStack {
            VStack(spacing: 0) {
                VideoPlayer(player: playback.player)
                    .aspectRatio(16 / 9, contentMode: .fit)
                    .background(Color.black)
                List {
                    Section {
                        LabeledContent {
                            Text(playback.destination)
                                .foregroundStyle(.secondary)
                        } label: {
                            Label("Playing on", systemImage: "play.tv")
                        }
                        HStack {
                            Label("Choose an AirPlay TV", systemImage: "airplayvideo")
                            Spacer()
                            RoutePicker().frame(width: 60, height: 44)
                        }
                    } footer: {
                        Text("AirPlay uses the system player. Keep this phone available; native OpenScreen receivers fetch the stream themselves.")
                    }
                    if let message = playback.message {
                        Section("Playback needs attention") {
                            Label(message, systemImage: "exclamationmark.triangle.fill")
                                .foregroundStyle(.orange)
                            Button("Retry source", systemImage: "arrow.clockwise", action: playback.retry)
                            Button("Skip source", systemImage: "forward.end", action: playback.skip)
                        }
                    }
                    Section("Queue (\(playback.queue.items.count))") {
                        if playback.queue.phase == .idle && playback.queue.current != nil {
                            Button("Play queue", systemImage: "play.fill", action: playback.retry)
                        }
                        ForEach(playback.queue.items) { item in
                            VStack(alignment: .leading, spacing: 4) {
                                Text(item.title.isEmpty ? "Video" : item.title)
                                    .font(.headline)
                                    .lineLimit(2)
                                HStack(spacing: 6) {
                                    Text(item.qualityLabel)
                                        .font(.caption.weight(.semibold))
                                        .padding(.horizontal, 7)
                                        .padding(.vertical, 2)
                                        .background(Color.accentColor.opacity(0.14), in: Capsule())
                                        .foregroundStyle(.tint)
                                    Text(item.safeDescription)
                                        .font(.caption)
                                        .foregroundStyle(.secondary)
                                        .lineLimit(1)
                                }
                            }
                            .padding(.vertical, 2)
                            .swipeActions { Button("Remove", role: .destructive) { playback.remove(id: item.id) } }
                        }
                        if playback.queue.items.isEmpty {
                            Text("No videos queued").foregroundStyle(.secondary)
                        }
                    }
                }
            }
            .navigationTitle("Now Playing")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Done") { dismiss() } }
                ToolbarItem(placement: .destructiveAction) {
                    Button("Stop", systemImage: "stop.fill") {
                        playback.stop()
                        dismiss()
                    }
                }
            }
        }
    }
}
