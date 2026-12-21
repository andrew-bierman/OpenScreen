import CastCore
import SwiftUI

struct NativeReceiverView: View {
    let candidate: MediaCandidate?
    @Environment(\.scenePhase) private var scenePhase
    @Environment(\.openURL) private var openURL
    @State private var tvToForget: TrustedDevice?
    @State private var confirmForget = false
    @Bindable var model: NativeReceiverModel
    let onClose: () -> Void
    var body: some View {
        NavigationStack {
            Form {
                Section {
                    Text(
                        "The TV fetches this public source directly. Cookies and browser credentials stay on your phone. Sources requiring a browser session may fail."
                    )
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
                                    .load(
                                        candidate.url,
                                        title: candidate.title,
                                        isPrivate: candidate.isPrivate,
                                        subtitles: candidate.subtitles.map(ReceiverSubtitle.init(track:))
                                    ),
                                    isPrivate: candidate.isPrivate)
                            }
                            Button("Add selected source to TV queue") {
                                model.send(
                                    .enqueue(
                                        candidate.url,
                                        title: candidate.title,
                                        isPrivate: candidate.isPrivate,
                                        subtitles: candidate.subtitles.map(ReceiverSubtitle.init(track:))
                                    ),
                                    isPrivate: candidate.isPrivate)
                            }
                            if let limit = model.status?.multiviewLimit {
                                Button("Add selected source to Multiview") {
                                    model.send(
                                        .addView(candidate.url, title: candidate.title, isPrivate: candidate.isPrivate),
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
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button("Done") { onClose() }.bold()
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
}
