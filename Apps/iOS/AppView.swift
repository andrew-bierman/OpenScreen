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
    @State private var selectedDestination: PlaybackDestination?

    private enum PlaybackDestination {
        case local(MediaCandidate)
        case cast(MediaCandidate)
        case receiver(MediaCandidate)

        var source: MediaCandidate {
            switch self {
            case .local(let source), .cast(let source), .receiver(let source): source
            }
        }
    }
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
        .sheet(item: $pendingSource, onDismiss: presentSelectedDestination) { source in
            NavigationStack {
                Form {
                    Section {
                        Button("This device or AirPlay") { selectDestination(.local(source)) }
                        Button("Chromecast or Google TV") { selectDestination(.cast(source)) }
                        Button("OpenScreen TV receiver") { selectDestination(.receiver(source)) }
                    } footer: {
                        Text("Choose where to play. A source may still require its website session.")
                    }
                }
                .navigationTitle("Play video")
                .navigationBarTitleDisplayMode(.inline)
                .toolbar {
                    ToolbarItem(placement: .cancellationAction) {
                        Button("Cancel") { pendingSource = nil }
                    }
                }
            }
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
                if selectedDestination?.source.isPrivate == true { selectedDestination = nil }
                if pendingSource?.isPrivate == true { pendingSource = nil }
            }
        }
    }

    private func selectDestination(_ destination: PlaybackDestination) {
        selectedDestination = destination
        pendingSource = nil
    }

    private func presentSelectedDestination() {
        guard let destination = selectedDestination else { return }
        selectedDestination = nil
        guard scenePhase != .background || !destination.source.isPrivate else { return }
        switch destination {
        case .local(let source):
            playback.play(source)
            showPlayer = true
        case .cast(let source):
            castSource = source
        case .receiver(let source):
            receiverSource = source
        }
    }
}
