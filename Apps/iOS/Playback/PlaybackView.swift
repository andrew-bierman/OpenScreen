import SwiftUI
import AVKit
import CastCore

struct PlaybackView: View {
    let playback: PlaybackController
    @Environment(\.dismiss) private var dismiss
    var body: some View {
        NavigationStack {
            VStack {
                VideoPlayer(player: playback.player)
                    .aspectRatio(16 / 9, contentMode: .fit)
                List {
                    Section {
                        LabeledContent("Playing on", value: playback.destination)
                        HStack {
                            Text("Choose an AirPlay TV")
                            Spacer()
                            RoutePicker().frame(width: 60, height: 44)
                        }
                        Text("AirPlay uses the system player. Keep this phone available; native OpenScreen receivers fetch the stream themselves.")
                            .foregroundStyle(.secondary)
                    }
                    if let message = playback.message {
                        Section("Playback needs attention") {
                            Text(message)
                            Button("Retry source", action: playback.retry)
                            Button("Skip source", action: playback.skip)
                        }
                    }
                    Section("Queue") {
                        if playback.queue.phase == .idle && playback.queue.current != nil { Button("Play queue", action: playback.retry) }
                        ForEach(playback.queue.items) { item in
                            VStack(alignment: .leading) {
                                Text(item.title.isEmpty ? "Video" : item.title).lineLimit(2)
                                Text("\(item.qualityLabel) · \(item.safeDescription)").font(.subheadline).foregroundStyle(.secondary)
                            }
                            .swipeActions { Button("Remove", role: .destructive) { playback.remove(id: item.id) } }
                        }
                        if playback.queue.items.isEmpty { Text("No videos queued").foregroundStyle(.secondary) }
                    }
                }
            }
            .navigationTitle("Now Playing")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Done") { dismiss() } }
                ToolbarItem(placement: .destructiveAction) { Button("Stop", systemImage: "stop.fill") { playback.stop(); dismiss() } }
            }
        }
    }
}
