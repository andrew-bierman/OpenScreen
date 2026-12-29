import CastCore
import SwiftUI

struct NativeReceiverView: View {
    let candidate: MediaCandidate?
    @Environment(\.scenePhase) private var scenePhase
    @Environment(\.openURL) private var openURL
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize
    @State private var tvToForget: TrustedDevice?
    @State private var confirmForget = false
    let model: NativeReceiverModel
    let onClose: () -> Void
    var body: some View {
        NavigationStack {
            Form {
                Section {
                    Text(model.message).accessibilityIdentifier("receiverStatus")
                    #if DEBUG
                        .accessibilityValue(Text(verbatim: model.status.map { status in
                            "\(status.phase) \(status.position * 1000) \(status.currentID?.uuidString ?? "-")"
                        } ?? ""))
                    #endif
                    if !model.awaitingApproval && !model.connected {
                        Button("Search again") { model.search() }
                        Button("Open Settings") {
                            if let url = URL(string: "app-settings:") { openURL(url) }
                        }
                    }
                } footer: {
                    Text(
                        "The TV fetches this public source directly. Cookies and browser credentials stay on your phone. Sources requiring a browser session may fail."
                    )
                }
                if !model.connected {
                    if model.awaitingApproval {
                        Section("Approve on your TV") {
                            Label("Waiting for TV approval", systemImage: "tv")
                            Text("Use your TV remote to allow this phone. Selecting a TV never starts playback automatically.")
                            Button("Cancel connection", role: .cancel) { model.cancelPairing() }
                        }
                    } else {
                        Section("Nearby TVs") {
                            if model.destinations.isEmpty {
                                ContentUnavailableView("No TVs found", systemImage: "tv", description: Text("Open OpenScreen on Apple TV and connect both devices to the same Wi-Fi."))
                            }
                            ForEach(model.destinations, id: \.endpoint) { destination in
                                Button {
                                    model.connect(to: destination)
                                } label: {
                                    VStack(alignment: .leading) {
                                        Text(NativeReceiverModel.name(destination))
                                        if model.destinations.filter({ NativeReceiverModel.name($0) == NativeReceiverModel.name(destination) }).count > 1 {
                                            Text("Device \(NativeReceiverModel.identityHint(destination))")
                                                .font(.subheadline).foregroundStyle(.secondary)
                                        }
                                    }
                                }
                                .accessibilityHint("Connect and request approval on this TV")
                            }
                        }
                        if !model.rememberedTVs.isEmpty {
                            Section("Remembered TVs") {
                                ForEach(model.rememberedTVs) { tv in
                                    LabeledContent(tv.name) {
                                        Button("Forget", role: .destructive) {
                                            tvToForget = tv
                                            confirmForget = true
                                        }
                                        .buttonStyle(.borderless)
                                        .accessibilityLabel("Forget \(tv.name)")
                                    }
                                }
                            }
                        }
                        Section {
                            Text("Approve the first connection on your TV. Future connections are remembered securely on these devices.")
                            Text("Only approve a request you just started. Nearby names do not verify a TV's identity.")
                                .foregroundStyle(.secondary)
                        }
                    }
                } else {
                    if model.hasControllerConflict {
                        Section("Controller conflict") {
                            Text("Another phone is controlling this TV.")
                            Button("Take Over TV Control") {
                                model.takeoverControl()
                            }
                            .accessibilityHint("Takes over playback control of this TV from the other phone")
                        }
                    }
                    if let status = model.status {
                        TVNowPlayingSection(model: model, status: status)
                        TVQueueSection(model: model, status: status)
                    }
                    if let candidate { selectedSource(candidate) }
                    if let tiles = model.status?.tiles {
                        Section("Multiview") {
                            Text(
                                "One stream supplies audio. Queue progression waits until you exit Multiview; streams are not time-synchronized."
                            )
                            ForEach(tiles) { tile in
                                // Separate rows: buttons sharing one form row all fire on a single tap.
                                VStack(alignment: .leading) {
                                    Text(tile.title).font(.headline)
                                    Text(tile.message ?? tile.phase)
                                }
                                .accessibilityElement(children: .combine)
                                Button(tile.hasAudio ? "Audio selected" : "Listen") {
                                    model.send(.focusAudio(tile.id))
                                }
                                .accessibilityLabel("\(tile.hasAudio ? "Audio selected for" : "Listen to") \(tile.title)")
                                Button("Fullscreen") { model.send(.expandView(tile.id)) }
                                    .accessibilityLabel("Fullscreen \(tile.title)")
                                Button("Retry stream") { model.send(.retryView(tile.id)) }
                                    .accessibilityLabel("Retry \(tile.title)")
                                Button("Remove stream", role: .destructive) {
                                    model.send(.removeView(tile.id))
                                }
                                .accessibilityLabel("Remove \(tile.title)")
                            }
                            Button("Return to grid") { model.send(.restoreGrid) }
                            Button("Exit Multiview") { model.send(.exitMultiview) }
                        }
                    }
                    Section {
                        Button("Continue browsing") { onClose() }
                        Button("Disconnect") { model.cancelPairing() }
                        Button("Forget this TV", role: .destructive) { tvToForget = nil; confirmForget = true }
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
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    DoneToolbarButton { onClose() }
                }
            }
            .task { if !model.connected { model.search() } }
            .onChange(of: scenePhase) { _, phase in
                if phase != .active { model.cancelPendingApproval() }
            }
            .confirmationDialog("Forget this TV?", isPresented: $confirmForget, titleVisibility: .visible) {
                Button("Forget TV", role: .destructive) {
                    if let tvToForget { model.forgetTV(fingerprint: tvToForget.fingerprint) }
                    else { model.forgetSelectedTV() }
                }
            } message: {
                Text("Connecting again will require approval on the TV.")
            }
        }
    }

    private func selectedSource(_ candidate: MediaCandidate) -> some View {
        Section("Selected on this phone") {
            Text(candidate.title.isEmpty ? "Video" : candidate.title).font(.headline).lineLimit(dynamicTypeSize.isAccessibilitySize ? nil : 3)
            Button("Play selected source (replace TV queue)") { model.sendSource(candidate, enqueue: false) }
            Button("Add selected source to TV queue") { model.sendSource(candidate, enqueue: true) }
            if let limit = model.status?.multiviewLimit {
                Button("Add selected source to Multiview") {
                    model.send(
                        .addView(candidate.url, title: candidate.title, isPrivate: candidate.isPrivate),
                        isPrivate: candidate.isPrivate)
                }
                .disabled((model.status?.tiles?.count ?? 0) >= limit)
                Text("Up to \(limit) independent streams. Device and source limits may reduce playback capacity.")
                    .font(.footnote).foregroundStyle(.secondary)
            }
        }
    }
}
