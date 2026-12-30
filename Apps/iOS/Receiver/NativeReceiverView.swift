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
                        if model.canReconnect, let lostTV = model.lostTV {
                            Button("Reconnect to \(lostTV.name)", systemImage: "arrow.clockwise") { model.reconnect() }
                                .accessibilityHint("Brings back the TV controls without starting playback")
                                .accessibilityIdentifier("receiverReconnect")
                        }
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
                            let nameCounts = Dictionary(model.destinations.map { (NativeReceiverModel.name($0), 1) }, uniquingKeysWith: +)
                            let rememberedFingerprints = Set(model.rememberedTVs.map(\.fingerprint))
                            ForEach(model.destinations, id: \.endpoint) { destination in
                                let tvName = NativeReceiverModel.name(destination)
                                let hasDuplicateName = (nameCounts[tvName] ?? 0) > 1
                                let isRemembered = NativeReceiverModel.fingerprint(destination).map { rememberedFingerprints.contains($0) } ?? false
                                let subtitleParts = [
                                    hasDuplicateName ? "Device \(NativeReceiverModel.identityHint(destination))" : nil,
                                    isRemembered ? "Remembered" : nil
                                ].compactMap(\.self)
                                Button {
                                    model.connect(to: destination)
                                } label: {
                                    HStack(spacing: 12) {
                                        Image(systemName: "appletv.fill")
                                            .foregroundStyle(isRemembered ? Color.accentColor : Color.secondary)
                                            .accessibilityHidden(true)
                                        VStack(alignment: .leading, spacing: 2) {
                                            Text(tvName)
                                                .foregroundStyle(.primary)
                                            if hasDuplicateName {
                                                Text("Device \(NativeReceiverModel.identityHint(destination))")
                                                    .font(.subheadline).foregroundStyle(.secondary)
                                            }
                                        }
                                        Spacer(minLength: 0)
                                        if isRemembered {
                                            Label("Remembered", systemImage: "checkmark.shield.fill")
                                                .font(.caption.weight(.semibold))
                                                .foregroundStyle(.tint)
                                                .labelStyle(.titleAndIcon)
                                        }
                                    }
                                    .contentShape(.rect)
                                }
                                .accessibilityLabel(tvName)
                                .accessibilityValue(subtitleParts.joined(separator: ", "))
                                .accessibilityHint(isRemembered
                                    ? "Reconnect to this remembered TV"
                                    : "Connect and request approval on this TV")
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
                        let expandedTileID = model.status?.expandedTileID
                        Section("Multiview") {
                            Text(
                                "One stream supplies audio. Queue progression waits until you exit Multiview; streams are not time-synchronized."
                            )
                            .font(.footnote)
                            .foregroundStyle(.secondary)
                            ForEach(Array(tiles.enumerated()), id: \.element.id) { index, tile in
                                multiviewTileRow(tile, number: index + 1, isExpanded: expandedTileID == tile.id)
                            }
                            if tiles.count > 1 {
                                Button("Cycle Audio", systemImage: "speaker.wave.2") {
                                    let currentIndex = tiles.firstIndex(where: \.hasAudio) ?? -1
                                    let nextTile = tiles[(currentIndex + 1) % tiles.count]
                                    model.send(.focusAudio(nextTile.id))
                                }
                                .accessibilityHint("Moves TV audio focus to the next multiview stream")
                            }
                            Button("Return to grid", systemImage: "rectangle.grid.2x2") { model.send(.restoreGrid) }
                            Button("Exit Multiview", systemImage: "xmark.circle") { model.send(.exitMultiview) }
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

    private func multiviewTileRow(_ tile: ReceiverTileStatus, number: Int, isExpanded: Bool) -> some View {
        let displayTitle = tile.title.isEmpty ? "Stream \(number)" : tile.title
        return VStack(alignment: .leading, spacing: 10) {
            HStack(alignment: .center, spacing: 10) {
                Text("\(number)")
                    .font(.caption.weight(.bold).monospacedDigit())
                    .foregroundStyle(tile.hasAudio ? Color.white : Color.secondary)
                    .frame(width: 24, height: 24)
                    .background(
                        tile.hasAudio ? Color.accentColor : Color.secondary.opacity(0.14),
                        in: Circle()
                    )
                    .accessibilityHidden(true)
                VStack(alignment: .leading, spacing: 2) {
                    Text(displayTitle)
                        .font(.headline)
                        .lineLimit(dynamicTypeSize.isAccessibilitySize ? nil : 2)
                    Text(tile.message ?? tile.phase)
                        .font(.subheadline)
                        .foregroundStyle(.secondary)
                        .lineLimit(dynamicTypeSize.isAccessibilitySize ? nil : 2)
                }
                Spacer(minLength: 4)
                if tile.hasAudio {
                    Label("Audio", systemImage: "speaker.wave.2.fill")
                        .font(.caption2.weight(.semibold))
                        .padding(.horizontal, 8)
                        .padding(.vertical, 4)
                        .background(Color.accentColor.opacity(0.16), in: Capsule())
                        .foregroundStyle(.tint)
                        .accessibilityHidden(true)
                }
                if isExpanded {
                    Label("Full", systemImage: "arrow.up.left.and.arrow.down.right")
                        .font(.caption2.weight(.semibold))
                        .padding(.horizontal, 8)
                        .padding(.vertical, 4)
                        .background(Color.indigo.opacity(0.16), in: Capsule())
                        .foregroundStyle(.indigo)
                        .accessibilityHidden(true)
                }
            }
            .accessibilityElement(children: .combine)
            .accessibilityLabel([
                displayTitle,
                tile.message ?? tile.phase,
                tile.hasAudio ? "Audio selected" : nil,
                isExpanded ? "Fullscreen" : nil
            ].compactMap(\.self).joined(separator: ", "))

            ViewThatFits(in: .horizontal) {
                HStack(spacing: 12) {
                    multiviewTileActions(for: tile, isExpanded: isExpanded)
                }
                VStack(alignment: .leading, spacing: 8) {
                    multiviewTileActions(for: tile, isExpanded: isExpanded)
                }
            }
            .buttonStyle(.borderless)
        }
        .padding(.vertical, 4)
    }

    @ViewBuilder
    private func multiviewTileActions(for tile: ReceiverTileStatus, isExpanded: Bool) -> some View {
        Button {
            model.send(.focusAudio(tile.id))
        } label: {
            Label(tile.hasAudio ? "Audio selected" : "Listen", systemImage: tile.hasAudio ? "speaker.wave.2.fill" : "speaker.wave.2")
                .font(.subheadline.weight(tile.hasAudio ? .semibold : .regular))
                .frame(minHeight: 44)
        }
        .accessibilityLabel("\(tile.hasAudio ? "Audio selected for" : "Listen to") \(tile.title)")

        Button {
            model.send(isExpanded ? .restoreGrid : .expandView(tile.id))
        } label: {
            Label(isExpanded ? "Grid" : "Fullscreen", systemImage: isExpanded ? "rectangle.grid.2x2" : "arrow.up.left.and.arrow.down.right")
                .font(.subheadline)
                .frame(minHeight: 44)
        }
        .accessibilityLabel(isExpanded ? "Return \(tile.title) to grid" : "Fullscreen \(tile.title)")

        Button {
            model.send(.retryView(tile.id))
        } label: {
            Label("Retry", systemImage: "arrow.clockwise")
                .font(.subheadline)
                .frame(minHeight: 44)
        }
        .accessibilityLabel("Retry \(tile.title)")

        Button(role: .destructive) {
            model.send(.removeView(tile.id))
        } label: {
            Label("Remove", systemImage: "trash")
                .font(.subheadline)
                .frame(minHeight: 44)
        }
        .accessibilityLabel("Remove \(tile.title)")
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
