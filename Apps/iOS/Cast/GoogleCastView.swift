import SwiftUI
import GoogleCastDynamic
import CastCore

struct GoogleCastView: View {
    let candidate: MediaCandidate?
    @Bindable var controller: GoogleCastController
    let onClose: () -> Void
    @State private var seekPosition: TimeInterval = 0
    @State private var isScrubbing = false
    @State private var showRemainingTime = false
    @ScaledMetric(relativeTo: .title2) private var playIconSize: CGFloat = 38
    var body: some View {
        NavigationStack {
            Form {
                Section {
                    HStack {
                        VStack(alignment: .leading, spacing: 2) {
                            Text("Choose a Cast device")
                            if controller.connected {
                                HStack(spacing: 6) {
                                    Circle()
                                        .fill(Color.green)
                                        .frame(width: 8, height: 8)
                                        .accessibilityHidden(true)
                                    Text(controller.deviceName ?? "Connected")
                                        .font(.caption.weight(.semibold))
                                        .foregroundStyle(.secondary)
                                }
                            }
                        }
                        Spacer()
                        GoogleCastButton().frame(width: 44, height: 44)
                    }
                    Text(controller.message ?? "Use the Cast button to connect. The receiver fetches the selected video directly.")
                } footer: {
                    Text("Browser cookies and page information are not forwarded. A source may fail if the TV cannot access or decode it.")
                }
                if let candidate {
                    Section("Selected source") {
                        if candidate.isPrivate {
                            Text("Private sources are unavailable for Google Cast while SDK session storage cannot be cleared reliably. Use local playback or the native OpenScreen TV receiver.")
                        } else {
                            Text(candidate.safeDescription)
                            Button("Play selected source", systemImage: "play.fill") { controller.load(candidate) }
                                .disabled(!controller.connected)
                            Button("Add selected source to Cast queue", systemImage: "text.badge.plus") { controller.enqueue(candidate) }
                                .disabled(!controller.connected)
                        }
                    }
                }
                if controller.connected {
                    Section("Receiver playback") {
                        VStack(alignment: .leading, spacing: 4) {
                            if let title = controller.currentTitle, !title.isEmpty {
                                Text(title)
                                    .font(.headline)
                            }
                            HStack(spacing: 6) {
                                Circle()
                                    .fill(phaseIndicatorColor)
                                    .frame(width: 8, height: 8)
                                    .accessibilityHidden(true)
                                Text(phaseText)
                                    .font(.subheadline)
                                    .foregroundStyle(.secondary)
                            }
                        }
                        .accessibilityElement(children: .combine)
                        Text(controller.queueCount == 1 ? "1 item in receiver queue" : "\(controller.queueCount) items in receiver queue")
                            .font(.subheadline)
                            .foregroundStyle(.secondary)
                        if controller.streamDuration > 0 {
                            let clampedPosition = min(max(seekPosition, 0), controller.streamDuration)
                            VStack(spacing: 4) {
                                Slider(
                                    value: $seekPosition,
                                    in: 0...controller.streamDuration,
                                    onEditingChanged: { editing in
                                        isScrubbing = editing
                                        if !editing {
                                            controller.seek(to: seekPosition)
                                        }
                                    }
                                )
                                .accessibilityLabel("Seek position")
                                .accessibilityHint("Adjusts the playback position on the Cast receiver")
                                HStack {
                                    Text(RemoteSeekState.formatClock(clampedPosition))
                                        .foregroundStyle(isScrubbing ? Color.accentColor : Color.secondary)
                                        .fontWeight(isScrubbing ? .semibold : .regular)
                                    if isScrubbing {
                                        Text("Scrubbing")
                                            .font(.caption2.weight(.semibold))
                                            .foregroundStyle(.tint)
                                            .accessibilityHidden(true)
                                    }
                                    Spacer()
                                    Button {
                                        showRemainingTime.toggle()
                                    } label: {
                                        Text(showRemainingTime
                                            ? RemoteSeekState.formatRemaining(position: clampedPosition, duration: controller.streamDuration)
                                            : RemoteSeekState.formatClock(controller.streamDuration))
                                            .foregroundStyle(.secondary)
                                    }
                                    .buttonStyle(.borderless)
                                    .accessibilityLabel(showRemainingTime ? "Remaining time" : "Total duration")
                                    .accessibilityHint("Toggles between remaining and total time")
                                }
                                .font(.caption.monospacedDigit())
                            }
                        }
                        castTransport
                        Button("Expanded controls", systemImage: "slider.horizontal.3") {
                            GCKCastContext.sharedInstance().presentDefaultExpandedMediaControls()
                        }
                        Button("Stop playback", systemImage: "stop.fill", role: .destructive) { controller.stop() }
                        Button("Disconnect", systemImage: "wifi.slash", role: .destructive) { controller.disconnect() }
                        Text("Google Cast plays one stream at a time. Multiview is available through the native OpenScreen TV receiver.")
                            .font(.footnote)
                            .foregroundStyle(.secondary)
                    }
                }
            }
            .navigationTitle("Google Cast")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    DoneToolbarButton { onClose() }
                }
            }
            .task {
                controller.start()
                while !Task.isCancelled {
                    if controller.connected {
                        controller.refreshPosition()
                    }
                    try? await Task.sleep(for: .seconds(1))
                }
            }
            .onChange(of: controller.streamPosition, initial: true) { _, newValue in
                if !isScrubbing {
                    seekPosition = newValue
                }
            }
        }
        .background { keyboardShortcutButtons }
    }

    private var keyboardShortcutButtons: some View {
        Group {
            if controller.connected {
                Button("Play or Pause") { controller.togglePlayPause() }
                    .keyboardShortcut(.space, modifiers: [])
                Button("Skip Back 15 Seconds") { controller.skip(by: -15) }
                    .keyboardShortcut(.leftArrow, modifiers: [])
                Button("Skip Forward 15 Seconds") { controller.skip(by: 15) }
                    .keyboardShortcut(.rightArrow, modifiers: [])
            }
            Button("Close Google Cast") { onClose() }
                .keyboardShortcut(.escape, modifiers: [])
        }
        .frame(width: 0, height: 0)
        .opacity(0.001)
        .allowsHitTesting(false)
        .accessibilityHidden(true)
    }

    private var castTransport: some View {
        let isPlaying = controller.phase == .playing
        return HStack {
            Button {
                controller.skip(by: -15)
            } label: {
                Image(systemName: "gobackward.15")
                    .font(.title2)
                    .frame(minWidth: 44, minHeight: 44)
                    .contentShape(.rect)
            }
            .accessibilityLabel("Skip back 15 seconds")
            .accessibilityHint("Rewinds the Cast receiver by 15 seconds")

            Spacer()

            Button {
                controller.togglePlayPause()
            } label: {
                Image(systemName: isPlaying ? "pause.circle.fill" : "play.circle.fill")
                    .font(.system(size: playIconSize))
                    .frame(minWidth: 44, minHeight: 44)
                    .contentShape(.rect)
            }
            .accessibilityLabel(isPlaying ? "Pause" : "Play")

            Spacer()

            Button {
                controller.skip(by: 15)
            } label: {
                Image(systemName: "goforward.15")
                    .font(.title2)
                    .frame(minWidth: 44, minHeight: 44)
                    .contentShape(.rect)
            }
            .accessibilityLabel("Skip forward 15 seconds")
            .accessibilityHint("Advances the Cast receiver by 15 seconds")

            Spacer()

            Button {
                controller.next()
            } label: {
                Image(systemName: "forward.end.fill")
                    .font(.title2)
                    .frame(minWidth: 44, minHeight: 44)
                    .contentShape(.rect)
            }
            .disabled(controller.queueCount <= 1)
            .accessibilityLabel("Next queued source")
        }
        .padding(.horizontal, 8)
        .padding(.vertical, 6)
        .frame(maxWidth: .infinity)
        .openScreenGlassSurface(in: Capsule(), includeLegacyRim: true)
        .buttonStyle(.borderless)
    }

    private var phaseIndicatorColor: Color {
        switch controller.phase {
        case .playing: .green
        case .loading: .orange
        case .failed: .red
        default: .secondary
        }
    }

    private var phaseText: String {
        switch controller.phase {
        case .disconnected: "Disconnected"
        case .idle: "Idle"
        case .loading: "Loading"
        case .playing: "Playing"
        case .paused: "Paused"
        case .failed(let message): message
        }
    }
}
