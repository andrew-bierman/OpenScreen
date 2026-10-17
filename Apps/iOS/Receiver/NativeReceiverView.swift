import SwiftUI
import CastCore

struct NativeReceiverView: View {
    let candidate: MediaCandidate
    @State private var model = NativeReceiverModel()
    var body: some View {
        NavigationStack {
            Form {
                Section {
                    Text("The TV fetches this public source directly. Cookies and browser credentials stay on your phone. Sources requiring a browser session may fail.")
                    Text(model.message).accessibilityIdentifier("receiverStatus")
                    Button("Search again") { model.search() }
                }
                if !model.connected {
                    Section("Nearby TVs") {
                        ForEach(model.destinations, id: \.self) { destination in
                            Button(NativeReceiverModel.name(destination)) { model.selected = destination }
                        }
                    }
                    if let selected = model.selected {
                        Section("Pair with \(NativeReceiverModel.name(selected))") {
                            Text("A TV name is only a discovery hint. Verify the code on your TV.")
                            SecureField("32-character TV code", text: $model.code)
                                .textInputAutocapitalization(.never).autocorrectionDisabled()
                                .accessibilityIdentifier("pairingCode")
                            Button("Pair with TV") { model.pair() }
                            Button("Cancel pairing", role: .cancel) { model.cancelPairing() }
                            Text("If pairing fails, generate a new code on the TV and retry. Reconnecting requires pairing again; the selected source stays here.")
                        }
                    }
                } else {
                    Section("TV playback") {
                        if let status = model.status {
                            Text("\(status.queueCount) items in TV queue")
                            if let title = status.currentTitle { Text(title).font(.headline) }
                        }
                        Button("Play") { model.send(.play) }
                        Button("Pause") { model.send(.pause) }
                        if let duration = model.status?.duration {
                            Slider(value: $model.seekPosition, in: 0...duration)
                                .accessibilityLabel("Seek position in seconds")
                            Button("Seek") { model.send(.seek(model.seekPosition)) }
                        } else { Text("Live or unknown duration: seeking unavailable.") }
                        Button("Play selected source (replace TV queue)") { model.send(.load(candidate.url, title: candidate.title)) }
                        Button("Add selected source to TV queue") { model.send(.enqueue(candidate.url, title: candidate.title)) }
                        Button("Next queued source") { model.send(.next) }
                        Button("Retry current source") { model.send(.retryCurrent) }
                        Button("Remove current source", role: .destructive) { model.send(.removeCurrent) }
                        Button("Disconnect") { model.cancelPairing() }
                    }
                }
            }
            .navigationTitle("Native Apple TV")
            .task { model.search() }
            .onDisappear { model.stopDiscovery(); model.cancelPairing() }
        }
    }
}
