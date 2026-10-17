import SwiftUI
import CastCore

struct AppView: View {
    @State private var playback = PlaybackController()
    @State private var showPlayer = false
    @State private var receiverSource: MediaCandidate?
    @State private var pendingSource: MediaCandidate?
    @Environment(\.scenePhase) private var scenePhase
    var body: some View {
        BrowserView(onPlay: { pendingSource = $0 }, onEnqueue: { source in
            playback.enqueue(source)
        }, onPrivateSessionEnded: { playback.closePrivatePlayback() })
        .confirmationDialog("Play video", isPresented: Binding(get: { pendingSource != nil }, set: { if !$0 { pendingSource = nil } }), presenting: pendingSource) { source in
            Button("This device or AirPlay") { playback.play(source); showPlayer = true; pendingSource = nil }
            Button("OpenScreen TV receiver") { receiverSource = source; pendingSource = nil }
        } message: { _ in Text("Choose where to play. A source may still require its website session.") }
        .sheet(isPresented: $showPlayer) { PlaybackView(playback: playback) }
        .sheet(item: $receiverSource) { NativeReceiverView(candidate: $0) }
        .safeAreaInset(edge: .bottom) {
            if playback.queue.current != nil && !showPlayer {
                Button { showPlayer = true } label: { Label("Now Playing · \(playback.queue.items.count) queued", systemImage: "play.rectangle") }
                    .buttonStyle(.bordered).padding(.horizontal).padding(.bottom, 4)
            }
        }
        .onChange(of: scenePhase) { _, phase in
            if phase == .background {
                playback.closePrivatePlayback()
                if receiverSource?.isPrivate == true { receiverSource = nil }
                if pendingSource?.isPrivate == true { pendingSource = nil }
            }
        }
    }
}
