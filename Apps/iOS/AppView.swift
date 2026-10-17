import CastCore
import SwiftUI

struct AppView: View {
    @State private var playback = PlaybackController()
    @State private var cast = GoogleCastController.shared
    @State private var showCastControls = false
    @State private var castSource: MediaCandidate?
    @State private var receiver = NativeReceiverModel()
    @State private var showReceiverControls = false
    @State private var showPlayer = false
    @State private var receiverSource: MediaCandidate?
    @State private var pendingSource: MediaCandidate?
    @Environment(\.scenePhase) private var scenePhase
    var body: some View {
        BrowserView(
            onPlay: { pendingSource = $0 },
            onEnqueue: { source in
                playback.enqueue(source)
            },
            onPrivateSessionEnded: {
                playback.closePrivatePlayback()
                receiver.closePrivateSession()
            }
        )
        .confirmationDialog(
            "Play video",
            isPresented: Binding(
                get: { pendingSource != nil }, set: { if !$0 { pendingSource = nil } }),
            presenting: pendingSource
        ) { source in
            Button("This device or AirPlay") {
                playback.play(source)
                showPlayer = true
                pendingSource = nil
            }
            Button("Chromecast or Google TV") {
                castSource = source
                pendingSource = nil
            }
            Button("OpenScreen TV receiver") {
                receiverSource = source
                pendingSource = nil
            }
        } message: { _ in
            Text("Choose where to play. A source may still require its website session.")
        }
        .task { cast.start() }
        .sheet(isPresented: $showCastControls) { GoogleCastView(candidate: nil, controller: cast) }
        .sheet(item: $castSource) { GoogleCastView(candidate: $0, controller: cast) }
        .sheet(isPresented: $showPlayer) { PlaybackView(playback: playback) }
        .sheet(isPresented: $showReceiverControls) {
            NativeReceiverView(candidate: nil, model: receiver)
        }
        .sheet(item: $receiverSource) { NativeReceiverView(candidate: $0, model: receiver) }
        .safeAreaInset(edge: .bottom) {
            VStack {
                if cast.connected {
                    Button("Cast controls") { showCastControls = true }.buttonStyle(.bordered)
                    if cast.phase == .playing || cast.phase == .paused || cast.phase == .loading {
                        GoogleCastMiniControls().frame(height: 72)
                    }
                }
                if receiver.connected {
                    Button("TV controls", systemImage: "tv") { showReceiverControls = true }
                        .buttonStyle(.bordered)
                }
                if playback.queue.current != nil && !showPlayer {
                    Button {
                        showPlayer = true
                    } label: {
                        Label(
                            "Now Playing · \(playback.queue.items.count) queued",
                            systemImage: "play.rectangle")
                    }
                    .buttonStyle(.bordered).padding(.horizontal).padding(.bottom, 4)
                }
            }
        }
        .onChange(of: scenePhase) { _, phase in
            if phase == .background {
                playback.closePrivatePlayback()
                receiver.closePrivateSession()
                if receiverSource?.isPrivate == true {
                    receiverSource = nil
                    receiver.cancelPairing()
                }
                if castSource?.isPrivate == true { castSource = nil }
                if pendingSource?.isPrivate == true { pendingSource = nil }
            }
        }
    }
}
