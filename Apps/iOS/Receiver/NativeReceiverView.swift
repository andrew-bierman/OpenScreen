import CastCore
import SwiftUI

struct NativeReceiverView: View {
    let candidate: MediaCandidate?
    @Environment(\.scenePhase) private var scenePhase
    @Environment(\.dismiss) private var dismiss
    @Bindable var model: NativeReceiverModel
    var body: some View {
        NavigationStack {
            Form {
                Section {
                    Text(
                        "The TV fetches this public source directly. Cookies and browser credentials stay on your phone. Sources requiring a browser session may fail."
                    )
                    Text(model.message).accessibilityIdentifier("receiverStatus")
                    Button("Search again") { model.search() }
                }
                if !model.connected {
                    Section("Nearby TVs") {
                        ForEach(model.destinations, id: \.self) { destination in
                            Button(NativeReceiverModel.name(destination)) {
                                model.selected = destination
                            }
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
                            Text(
                                "If pairing fails, generate a new code on the TV and retry. Reconnecting requires pairing again; the selected source stays here."
                            )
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
                        if let duration = model.status?.duration, model.status?.tiles == nil {
                            Slider(value: $model.seekPosition, in: 0...duration)
                                .accessibilityLabel("Seek position in seconds")
                            Button("Seek") { model.send(.seek(model.seekPosition)) }
                        } else {
                            Text("Live or unknown duration: seeking unavailable.")
                        }
                        if let candidate {
                            Button("Play selected source (replace TV queue)") {
                                model.send(
                                    .load(candidate.url, title: candidate.title),
                                    isPrivate: candidate.isPrivate)
                            }
                            Button("Add selected source to TV queue") {
                                model.send(
                                    .enqueue(candidate.url, title: candidate.title),
                                    isPrivate: candidate.isPrivate)
                            }
                            if let limit = model.status?.multiviewLimit {
                                Button("Add selected source to Multiview") {
                                    model.send(
                                        .addView(candidate.url, title: candidate.title),
                                        isPrivate: candidate.isPrivate)
                                }
                                .disabled((model.status?.tiles?.count ?? 0) >= limit)
                                Text(
                                    "Up to \(limit) independent streams. Device and source limits may reduce playback capacity."
                                )
                            }
                        }
                    }
                    if let tiles = model.status?.tiles {
                        Section("Multiview") {
                            Text(
                                "One stream supplies audio. Queue progression waits until you exit Multiview; streams are not time-synchronized."
                            )
                            ForEach(tiles) { tile in
                                VStack(alignment: .leading) {
                                    Text(tile.title).font(.headline)
                                    Text(tile.message ?? tile.phase)
                                    Button(tile.hasAudio ? "Audio selected" : "Listen") {
                                        model.send(.focusAudio(tile.id))
                                    }
                                    Button("Fullscreen") { model.send(.expandView(tile.id)) }
                                    Button("Retry stream") { model.send(.retryView(tile.id)) }
                                    Button("Remove stream", role: .destructive) {
                                        model.send(.removeView(tile.id))
                                    }
                                }
                            }
                            Button("Return to grid") { model.send(.restoreGrid) }
                            Button("Exit Multiview") { model.send(.exitMultiview) }
                        }
                    }
                    Section {
                        if model.status?.tiles == nil {
                            Button("Next queued source") { model.send(.next) }
                            Button("Retry current source") { model.send(.retryCurrent) }
                            Button("Remove current source", role: .destructive) {
                                model.send(.removeCurrent)
                            }
                        }
                        Button("Continue browsing") { dismiss() }
                        Button("Disconnect") { model.cancelPairing() }
                    }
                }
            }
            .privacySensitive(model.hasPrivateSources || candidate?.isPrivate == true)
            .overlay {
                if scenePhase != .active
                    && (model.hasPrivateSources || candidate?.isPrivate == true)
                {
                    Rectangle().fill(.background).overlay { Text("Private playback") }
                }
            }
            .navigationTitle("Native Apple TV")
            .task { if !model.connected { model.search() } }
            .onDisappear { model.stopDiscovery() }
        }
    }
}
