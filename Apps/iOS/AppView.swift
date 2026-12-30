import CastCore
import SwiftUI

struct AppView: View {
    @State private var playback = PlaybackController()
    @State private var privateCover = PrivatePlaybackCover()
    @State private var cast = GoogleCastController.shared
    @State private var receiver = NativeReceiverModel()
    @State private var showPlayer = false
    @State private var showSimulatedTV = false
    @State private var activePanel: SecondaryPanel?
    @State private var pendingSource: MediaCandidate?
    @State private var selectedDestination: PlaybackDestination?
    @State private var pageRequest: BrowserPageRequest?

    private enum SecondaryPanel: Identifiable {
        case cast(MediaCandidate?)
        case receiver(MediaCandidate?)

        var id: String {
            switch self {
            case .cast(let source): "cast-\(source?.id ?? "none")"
            case .receiver(let source): "receiver-\(source?.id ?? "none")"
            }
        }

        var isPrivate: Bool {
            switch self {
            case .cast(let source), .receiver(let source):
                source?.isPrivate == true
            }
        }
    }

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
    @Environment(\.verticalSizeClass) private var verticalSizeClass

    private var isCompactHeight: Bool { verticalSizeClass == .compact }

    private var isReceiverPanelOpen: Bool {
        if case .receiver = activePanel { true } else { false }
    }

    var body: some View {
        BrowserView(
            onPlay: { pendingSource = $0 },
            onEnqueue: { source in
                playback.enqueue(source)
            },
            isQueued: { source in
                playback.queue.items.contains { $0.id == source.id }
            },
            onPrivateSessionEnded: {
                playback.closePrivatePlayback()
                receiver.closePrivateSession()
                discardPrivateSelections()
            },
            pageRequest: pageRequest,
            isCompanionPanelOpen: activePanel != nil,
            onPanelOpened: { activePanel = nil },
            onPlaySample: playSample,
            onTrySimulatedTV: {
                playback.player.pause()
                showSimulatedTV = true
            },
            sessionActions: sessionActions,
            hasMiniControls: showsCastMiniControls
        ) {
            if showsCastMiniControls {
                GoogleCastMiniControls()
                    .frame(height: isCompactHeight ? 52 : 72)
            }
        }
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
                        if #available(iOS 26, *) {
                            Button("Cancel", systemImage: "xmark") { pendingSource = nil }
                        } else {
                            Button("Cancel") { pendingSource = nil }
                        }
                    }
                }
            }
            .presentationDetents([.medium, .large])
            .presentationSizing(.form)
        }
        .task {
            cast.start()
            privateCover.start { playback.queue.items.contains(where: \.isPrivate) }
        }
        .adaptivePanel(isPresented: activePanel != nil, onDismiss: { activePanel = nil }) {
            if let activePanel {
                panelView(for: activePanel)
            }
        }
        .sheet(isPresented: $showPlayer) {
            PlaybackView(playback: playback) { source in
                pageRequest = BrowserPageRequest(url: source.pageURL, isPrivate: source.isPrivate)
            }
            .presentationSizing(.page)
        }
        .sheet(isPresented: $showSimulatedTV) { SimulatedReceiverView().presentationSizing(.form) }
        .onChange(of: scenePhase) { _, phase in
            if phase == .background {
                let hadQueue = playback.queue.current != nil
                playback.closePrivatePlayback()
                if hadQueue, playback.queue.current == nil { showPlayer = false }
                receiver.closePrivateSession()
                discardPrivateSelections()
            }
        }
        // Owned here rather than by the panel view, which is rebuilt when the size class changes.
        .onChange(of: isReceiverPanelOpen) { _, isOpen in
            if !isOpen {
                receiver.stopDiscovery()
                receiver.cancelPendingApproval()
            }
        }
    }

    private func discardPrivateSelections() {
        if let activePanel, activePanel.isPrivate {
            if case .receiver = activePanel { receiver.cancelPairing() }
            self.activePanel = nil
        }
        if selectedDestination?.source.isPrivate == true { selectedDestination = nil }
        if pendingSource?.isPrivate == true { pendingSource = nil }
        if pageRequest?.isPrivate == true { pageRequest = nil }
    }

    @ViewBuilder
    private func panelView(for panel: SecondaryPanel) -> some View {
        switch panel {
        case .cast(let source):
            GoogleCastView(candidate: source, controller: cast, onClose: { activePanel = nil })
        case .receiver(let source):
            NativeReceiverView(candidate: source, model: receiver, onClose: { activePanel = nil })
        }
    }

    private var showsCastMiniControls: Bool {
        cast.connected && (cast.phase == .playing || cast.phase == .paused || cast.phase == .loading)
    }

    private var showsNowPlaying: Bool { playback.queue.current != nil && !showPlayer }

    private var sessionActions: [BrowserSessionAction] {
        var actions: [BrowserSessionAction] = []
        if cast.connected {
            actions.append(
                BrowserSessionAction(
                    id: "cast",
                    title: "Cast controls",
                    horizontalTitle: "Cast controls",
                    systemImage: "tv.and.mediabox",
                    badgeCount: nil,
                    isProminent: false,
                    fillsHorizontalBar: false,
                    accessibilityLabel: nil,
                    action: { activePanel = .cast(nil) }
                )
            )
        }
        if receiver.connected {
            actions.append(
                BrowserSessionAction(
                    id: "receiver",
                    title: "TV controls",
                    horizontalTitle: "TV controls",
                    systemImage: "tv",
                    badgeCount: nil,
                    isProminent: false,
                    fillsHorizontalBar: false,
                    accessibilityLabel: nil,
                    action: { activePanel = .receiver(nil) }
                )
            )
        } else if receiver.canReconnect {
            actions.append(
                BrowserSessionAction(
                    id: "receiver-reconnect",
                    title: "Reconnect TV",
                    horizontalTitle: "Reconnect TV",
                    systemImage: "tv",
                    badgeCount: nil,
                    isProminent: false,
                    fillsHorizontalBar: false,
                    accessibilityLabel: nil,
                    action: {
                        activePanel = .receiver(nil)
                        receiver.reconnect()
                    }
                )
            )
        }
        if showsNowPlaying {
            let count = playback.queue.items.count
            let fullTitle = "Now Playing · \(count) queued"
            actions.append(
                BrowserSessionAction(
                    id: "now-playing",
                    title: "Now Playing",
                    horizontalTitle: fullTitle,
                    systemImage: "play.fill",
                    badgeCount: count,
                    isProminent: true,
                    fillsHorizontalBar: true,
                    accessibilityLabel: fullTitle,
                    action: { showPlayer = true }
                )
            )
        }
        return actions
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
            }
            .padding(.vertical, 4)
            .contentShape(.rect)
        }
        .accessibilityLabel(title)
        .accessibilityValue(subtitle)
        .accessibilityHint("Selects this playback destination")
    }

    private func playSample() {
        guard let source = try? DemoMedia.Clip.aurora.candidate() else { return }
        playback.play(source)
        showPlayer = true
    }

    private func selectDestination(_ destination: PlaybackDestination) {
        selectedDestination = destination
        pendingSource = nil
    }

    private func presentSelectedDestination() {
        guard let destination = selectedDestination else { return }
        selectedDestination = nil
        // Private video must not start while the app is leaving, because the cover has already been decided.
        guard scenePhase == .active || !destination.source.isPrivate else { return }
        switch destination {
        case .local(let source):
            playback.play(source)
            showPlayer = true
        case .cast(let source):
            activePanel = .cast(source)
        case .receiver(let source):
            activePanel = .receiver(source)
        }
    }
}
