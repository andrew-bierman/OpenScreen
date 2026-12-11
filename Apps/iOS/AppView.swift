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
                List {
                    Section {
                        destinationRow(
                            title: "This device or AirPlay",
                            subtitle: "Play locally or hand off via AirPlay",
                            icon: "airplayvideo",
                            tint: .blue
                        ) { selectDestination(.local(source)) }
                        destinationRow(
                            title: "Chromecast or Google TV",
                            subtitle: "Cast to a nearby Google Cast device",
                            icon: "tv.and.mediabox",
                            tint: .teal
                        ) { selectDestination(.cast(source)) }
                        destinationRow(
                            title: "OpenScreen TV receiver",
                            subtitle: "Encrypted Apple TV playback & Multiview",
                            icon: "appletv.fill",
                            tint: .indigo
                        ) { selectDestination(.receiver(source)) }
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
            .presentationDetents([.medium])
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
            VStack(spacing: 8) {
                if cast.connected {
                    Button {
                        showCastControls = true
                    } label: {
                        Label("Cast controls", systemImage: "tv.and.mediabox")
                            .font(.subheadline.weight(.semibold))
                            .padding(.horizontal, 16)
                            .padding(.vertical, 10)
                            .background(.regularMaterial, in: Capsule())
                    }
                    if cast.phase == .playing || cast.phase == .paused || cast.phase == .loading {
                        GoogleCastMiniControls().frame(height: 72)
                    }
                }
                if receiver.connected {
                    Button {
                        showReceiverControls = true
                    } label: {
                        Label("TV controls", systemImage: "tv")
                            .font(.subheadline.weight(.semibold))
                            .padding(.horizontal, 16)
                            .padding(.vertical, 10)
                            .background(.regularMaterial, in: Capsule())
                    }
                }
                if playback.queue.current != nil && !showPlayer {
                    Button {
                        showPlayer = true
                    } label: {
                        HStack(spacing: 10) {
                            Image(systemName: "play.fill")
                                .foregroundStyle(.tint)
                            Text("Now Playing · \(playback.queue.items.count) queued")
                                .font(.subheadline.weight(.semibold))
                            Spacer(minLength: 0)
                            Image(systemName: "chevron.up")
                                .font(.caption.weight(.semibold))
                                .foregroundStyle(.secondary)
                        }
                        .padding(.horizontal, 16)
                        .padding(.vertical, 11)
                        .background(.regularMaterial, in: Capsule())
                        .overlay { Capsule().strokeBorder(Color.primary.opacity(0.08), lineWidth: 0.5) }
                    }
                    .buttonStyle(.plain)
                    .padding(.horizontal, 14)
                    .padding(.bottom, 4)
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

    private func destinationRow(title: String, subtitle: String, icon: String, tint: Color, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            HStack(spacing: 14) {
                Image(systemName: icon)
                    .font(.body.weight(.semibold))
                    .foregroundStyle(.white)
                    .frame(width: 36, height: 36)
                    .background(tint.gradient, in: RoundedRectangle(cornerRadius: 9))
                    .accessibilityHidden(true)
                VStack(alignment: .leading, spacing: 2) {
                    Text(title).font(.headline).foregroundStyle(.primary)
                    Text(subtitle).font(.caption).foregroundStyle(.secondary)
                }
                Spacer(minLength: 0)
                Image(systemName: "chevron.right")
                    .font(.footnote.weight(.semibold))
                    .foregroundStyle(.tertiary)
                    .accessibilityHidden(true)
            }
            .padding(.vertical, 4)
        }
        .accessibilityLabel(title)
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
