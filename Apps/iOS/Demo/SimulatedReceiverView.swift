import CastCore
import SwiftUI

/// Shows the TV's screen and the phone's controls together, so one device can run the whole TV flow.
struct SimulatedReceiverView: View {
    @Environment(\.dismiss) private var dismiss
    @State private var receiver = SimulatedReceiver()
    @State private var seekPosition = 0.0
    @State private var isScrubbing = false

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    tvScreen
                        .listRowInsets(EdgeInsets())
                } header: {
                    Text("TV screen")
                } footer: {
                    Text("A simulation that runs only on this device. It needs no Apple TV, network or account.")
                }
                Section {
                    Text(receiver.message).accessibilityIdentifier("simulatedReceiverStatus")
                }
                switch receiver.phase {
                case .searching:
                    Section("Nearby TVs") {
                        ProgressView("Searching…")
                    }
                case .found:
                    Section("Nearby TVs") {
                        Button(SimulatedReceiver.name, systemImage: "appletv.fill") { receiver.connect() }
                            .accessibilityHint("Connect and request approval on this TV")
                    }
                case .awaitingApproval:
                    Section {
                        Button("Allow") { receiver.approve() }
                        Button("Decline", role: .destructive) { receiver.decline() }
                    } header: {
                        Text("On the TV")
                    } footer: {
                        Text("On a real Apple TV, you choose this with the TV remote.")
                    }
                case .connected:
                    connectedSections
                }
            }
            .navigationTitle("Simulated TV")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    DoneToolbarButton { dismiss() }
                }
            }
        }
        .onAppear { receiver.search() }
        .onDisappear { receiver.stop() }
    }

    private var tvScreen: some View {
        ZStack {
            Color.black
            if receiver.currentTitle != nil {
                MultiviewVideoSurface(player: receiver.player)
            } else {
                VStack(spacing: 8) {
                    Image(systemName: "play.tv.fill")
                        .font(.largeTitle)
                        .accessibilityHidden(true)
                    Text(receiver.phase == .awaitingApproval ? "Allow this phone to control playback?" : "Ready to connect")
                        .font(.headline)
                        .multilineTextAlignment(.center)
                }
                .foregroundStyle(.white)
                .padding()
            }
        }
        .aspectRatio(16 / 9, contentMode: .fit)
    }

    @ViewBuilder
    private var connectedSections: some View {
        Section("Send a sample to the TV") {
            ForEach(DemoMedia.Clip.allCases) { clip in
                Button(clip.title, systemImage: "play.rectangle") {
                    seekPosition = 0
                    receiver.send(.load(clip.url, title: clip.title))
                }
            }
        }
        if let title = receiver.currentTitle {
            Section("TV playback") {
                // The player's state is not observable, so read it once a second like the TV's status updates.
                TimelineView(.periodic(from: .now, by: 1)) { _ in
                    let status = receiver.status
                    LabeledContent(title, value: status.message ?? status.phase)
                        .accessibilityElement(children: .ignore)
                        .accessibilityLabel(title)
                        .accessibilityValue(status.message ?? status.phase)
                        .accessibilityIdentifier("simulatedPlaybackStatus")
                }
                HStack {
                    Button {
                        let current = receiver.status.position
                        let target = SeekBounds.clamped(current - 10, duration: receiver.status.duration)
                        seekPosition = target
                        receiver.send(.seek(target))
                    } label: {
                        Image(systemName: "gobackward.10")
                            .font(.title2)
                            .frame(minWidth: 44, minHeight: 44)
                            .contentShape(.rect)
                    }
                    .accessibilityLabel("Back 10 seconds")
                    Spacer()
                    Button {
                        receiver.send(.play)
                    } label: {
                        Image(systemName: "play.circle.fill")
                            .font(.title)
                            .frame(minWidth: 44, minHeight: 44)
                            .contentShape(.rect)
                    }
                    .accessibilityLabel("Play")
                    Spacer()
                    Button {
                        receiver.send(.pause)
                    } label: {
                        Image(systemName: "pause.circle.fill")
                            .font(.title)
                            .frame(minWidth: 44, minHeight: 44)
                            .contentShape(.rect)
                    }
                    .accessibilityLabel("Pause")
                    Spacer()
                    Button {
                        let current = receiver.status.position
                        let target = SeekBounds.clamped(current + 10, duration: receiver.status.duration)
                        seekPosition = target
                        receiver.send(.seek(target))
                    } label: {
                        Image(systemName: "goforward.10")
                            .font(.title2)
                            .frame(minWidth: 44, minHeight: 44)
                            .contentShape(.rect)
                    }
                    .accessibilityLabel("Forward 10 seconds")
                }
                .padding(.horizontal, 8)
                .padding(.vertical, 6)
                .frame(maxWidth: .infinity)
                .openScreenGlassSurface(in: Capsule(), includeLegacyRim: true)
                .buttonStyle(.borderless)
                TimelineView(.periodic(from: .now, by: 1)) { _ in
                    let status = receiver.status
                    if let range = SeekBounds.range(duration: status.duration) {
                        let rawDisplayed = isScrubbing ? seekPosition : status.position
                        let displayed = min(max(rawDisplayed.isFinite ? rawDisplayed : 0, 0), range.upperBound)
                        VStack(spacing: 4) {
                            Slider(
                                value: Binding(
                                    get: { displayed },
                                    set: { seekPosition = $0 }
                                ),
                                in: range,
                                onEditingChanged: { editing in
                                    isScrubbing = editing
                                    if !editing {
                                        receiver.send(.seek(SeekBounds.clamped(seekPosition, duration: status.duration)))
                                    }
                                }
                            )
                            .accessibilityLabel("Seek position in seconds")
                            HStack {
                                Text(RemoteSeekState.formatClock(displayed))
                                    .foregroundStyle(isScrubbing ? Color.accentColor : Color.secondary)
                                Spacer()
                                Text(RemoteSeekState.formatClock(range.upperBound))
                                    .foregroundStyle(.secondary)
                            }
                            .font(.caption.monospacedDigit())
                        }
                    } else {
                        Text("Loading…").foregroundStyle(.secondary)
                    }
                }
                Button("Seek", systemImage: "arrow.left.and.right") {
                    receiver.send(.seek(SeekBounds.clamped(seekPosition, duration: receiver.status.duration)))
                }
                Button("Stop playback", systemImage: "stop.fill", role: .destructive) { receiver.send(.stop) }
            }
        }
        Section {
            Button("Disconnect") { receiver.disconnect() }
        }
    }
}
