import SwiftUI
import GoogleCastDynamic
import CastCore

struct GoogleCastView: View {
    let candidate: MediaCandidate?
    @Bindable var controller: GoogleCastController
    let onClose: () -> Void
    @State private var seekPosition: TimeInterval = 0
    @State private var isScrubbing = false
    var body: some View {
        NavigationStack {
            Form {
                Section {
                    HStack {
                        Text("Choose a Cast device")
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
                            Button("Play selected source") { controller.load(candidate) }
                                .disabled(!controller.connected)
                            Button("Add selected source to Cast queue") { controller.enqueue(candidate) }
                                .disabled(!controller.connected)
                        }
                    }
                }
                if controller.connected {
                    Section("Receiver playback") {
                        Text(phaseText)
                        Text(controller.queueCount == 1 ? "1 item in receiver queue" : "\(controller.queueCount) items in receiver queue")
                        Button("Expanded controls") { GCKCastContext.sharedInstance().presentDefaultExpandedMediaControls() }
                        Button("Play") { controller.play() }
                        Button("Pause") { controller.pause() }
                        if controller.streamDuration > 0 {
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
                        }
                        Button("Back 15s", systemImage: "gobackward.15") { controller.skip(by: -15) }
                            .accessibilityLabel("Skip back 15 seconds")
                            .accessibilityHint("Rewinds the Cast receiver by 15 seconds")
                        Button("Forward 15s", systemImage: "goforward.15") { controller.skip(by: 15) }
                            .accessibilityLabel("Skip forward 15 seconds")
                            .accessibilityHint("Advances the Cast receiver by 15 seconds")
                        Button("Next queued source") { controller.next() }
                        Button("Stop playback", role: .destructive) { controller.stop() }
                        Button("Disconnect", role: .destructive) { controller.disconnect() }
                        Text("Google Cast plays one stream at a time. Multiview is available through the native OpenScreen TV receiver.")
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
                    controller.refreshPosition()
                    try? await Task.sleep(for: .seconds(1))
                }
            }
            .onChange(of: controller.streamPosition, initial: true) { _, newValue in
                if !isScrubbing {
                    seekPosition = newValue
                }
            }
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
