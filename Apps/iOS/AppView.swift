import CastCore
import SwiftUI

struct AppView: View {
    @State private var playback = PlaybackController()
    @State private var cast = GoogleCastController.shared
    @State private var receiver = NativeReceiverModel()
    @State private var showPlayer = false
    @State private var activePanel: SecondaryPanel?
    @State private var pendingSource: MediaCandidate?
    @State private var selectedDestination: PlaybackDestination?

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
    @Environment(\.horizontalSizeClass) private var horizontalSizeClass
    @Environment(\.verticalSizeClass) private var verticalSizeClass

    private var isCompactHeight: Bool { verticalSizeClass == .compact }

    private var compactPanelBinding: Binding<SecondaryPanel?> {
        Binding(
            get: { horizontalSizeClass == .regular ? nil : activePanel },
            // Moving between sheet and inspector must not read as the user closing the panel.
            set: { if horizontalSizeClass != .regular { activePanel = $0 } }
        )
    }

    private var regularInspectorBinding: Binding<Bool> {
        Binding(
            get: { horizontalSizeClass == .regular && activePanel != nil },
            set: { if !$0 && horizontalSizeClass == .regular { activePanel = nil } }
        )
    }

    private var isReceiverPanelOpen: Bool {
        if case .receiver = activePanel { true } else { false }
    }

    var body: some View {
        BrowserView(
            onPlay: { pendingSource = $0 },
            onEnqueue: { source in
                playback.enqueue(source)
            },
            onPrivateSessionEnded: {
                playback.closePrivatePlayback()
                receiver.closePrivateSession()
                discardPrivateSelections()
            },
            isCompanionPanelOpen: activePanel != nil,
            onPanelOpened: { activePanel = nil }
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
        .sheet(item: compactPanelBinding) { panelView(for: $0) }
        .inspector(isPresented: regularInspectorBinding) {
            if let activePanel {
                panelView(for: activePanel)
                    .inspectorColumnWidth(min: 300, ideal: 360, max: 420)
            }
        }
        .sheet(isPresented: $showPlayer) {
            PlaybackView(playback: playback)
                .presentationSizing(.page)
        }
        .safeAreaInset(edge: .bottom) {
            bottomOverlayControls
        }
        .onChange(of: scenePhase) { _, phase in
            if phase == .background {
                playback.closePrivatePlayback()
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

    private var bottomOverlayControls: some View {
        VStack(spacing: isCompactHeight ? 4 : 8) {
            if cast.connected || receiver.connected {
                if isCompactHeight {
                    HStack(spacing: 6) {
                        if cast.connected { castControlsButton }
                        if receiver.connected { tvControlsButton }
                    }
                } else {
                    if cast.connected { castControlsButton }
                    if receiver.connected { tvControlsButton }
                }
            }
            if cast.connected && (cast.phase == .playing || cast.phase == .paused || cast.phase == .loading) {
                GoogleCastMiniControls()
                    .frame(height: isCompactHeight ? 52 : 72)
            }
            if playback.queue.current != nil && !showPlayer {
                Button {
                    showPlayer = true
                } label: {
                    HStack(spacing: isCompactHeight ? 8 : 10) {
                        Image(systemName: "play.fill")
                            .foregroundStyle(.tint)
                        Text("Now Playing · \(playback.queue.items.count) queued")
                            .font(isCompactHeight ? .footnote.weight(.semibold) : .subheadline.weight(.semibold))
                        Spacer(minLength: 0)
                        Image(systemName: "chevron.up")
                            .font(.caption.weight(.semibold))
                            .foregroundStyle(.secondary)
                    }
                    .padding(.horizontal, isCompactHeight ? 12 : 16)
                    .padding(.vertical, isCompactHeight ? 7 : 11)
                    .background(.regularMaterial, in: Capsule())
                    .overlay { Capsule().strokeBorder(Color.primary.opacity(0.08), lineWidth: 0.5) }
                }
                .buttonStyle(.plain)
                .padding(.horizontal, 14)
                .padding(.bottom, isCompactHeight ? 2 : 4)
            }
        }
    }

    private var castControlsButton: some View {
        Button {
            activePanel = .cast(nil)
        } label: {
            Label("Cast controls", systemImage: "tv.and.mediabox")
                .font(isCompactHeight ? .footnote.weight(.semibold) : .subheadline.weight(.semibold))
                .padding(.horizontal, isCompactHeight ? 12 : 16)
                .padding(.vertical, isCompactHeight ? 6 : 10)
                .background(.regularMaterial, in: Capsule())
        }
    }

    private var tvControlsButton: some View {
        Button {
            activePanel = .receiver(nil)
        } label: {
            Label("TV controls", systemImage: "tv")
                .font(isCompactHeight ? .footnote.weight(.semibold) : .subheadline.weight(.semibold))
                .padding(.horizontal, isCompactHeight ? 12 : 16)
                .padding(.vertical, isCompactHeight ? 6 : 10)
                .background(.regularMaterial, in: Capsule())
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
            activePanel = .cast(source)
        case .receiver(let source):
            activePanel = .receiver(source)
        }
    }
}
