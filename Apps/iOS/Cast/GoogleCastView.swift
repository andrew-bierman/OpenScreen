import SwiftUI
import GoogleCastDynamic
import CastCore

struct GoogleCastView: View {
    let candidate: MediaCandidate?
    @Bindable var controller: GoogleCastController
    let onClose: () -> Void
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
            .task { controller.start() }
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
