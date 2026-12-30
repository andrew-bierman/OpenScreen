import CastCore
import SwiftUI

/// Playback of the TV's current video: what it is, where it is, and the controls for it.
struct TVNowPlayingSection: View {
    let model: NativeReceiverModel
    let status: ReceiverStatus
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize
    @State private var confirmStop = false
    @State private var showRemainingTime = false
    @ScaledMetric(relativeTo: .title2) private var playIconSize: CGFloat = 40

    private var phase: ReceiverPhase? { ReceiverPhase(rawValue: status.phase) }
    private var hasVideo: Bool { status.currentID != nil || status.isMultiview }
    private var isActive: Bool { Self.isActive(status: status) }

    nonisolated static func isActive(status: ReceiverStatus) -> Bool {
        if let tiles = status.tiles {
            return tiles.contains { isActivePhase($0.phase) }
        }
        return isActivePhase(status.phase)
    }

    nonisolated private static func isActivePhase(_ raw: String) -> Bool {
        switch ReceiverPhase(rawValue: raw) {
        case .playing, .buffering, .loading: true
        default: false
        }
    }
    /// An older TV reports no list, so Next stays available there.
    private var hasNext: Bool {
        guard let queue = status.queue else { return true }
        guard let index = queue.items.firstIndex(where: { $0.id == status.currentID }) else { return status.queueCount > 1 }
        return queue.firstIndex + index + 1 < status.queueCount
    }

    var body: some View {
        Section("Now playing on TV") {
            VStack(alignment: .leading, spacing: 4) {
                if hasVideo, let title = status.currentTitle {
                    Text(title.isEmpty ? "Video" : title).font(.headline).lineLimit(dynamicTypeSize.isAccessibilitySize ? nil : 3)
                }
                HStack(spacing: 6) {
                    Circle()
                        .fill(phaseIndicatorColor)
                        .frame(width: 8, height: 8)
                        .accessibilityHidden(true)
                    Text(stateText).font(.subheadline).foregroundStyle(.secondary)
                }
            }
            .accessibilityElement(children: .combine)
            .accessibilityIdentifier("tvPlaybackState")
            if let duration, !status.isMultiview { timeline(duration) }
            if hasVideo { transport }
            // Always offered: a source that never finishes loading does not report a failure.
            if hasVideo, !status.isMultiview {
                Button("Retry current source", systemImage: "arrow.clockwise") { model.send(.retryCurrent) }
            }
            if let tracks = status.subtitles, !tracks.isEmpty, status.supportsItemCommands, !status.isMultiview {
                SubtitlePickerRow(
                    tracks: tracks,
                    selected: status.selectedSubtitle,
                    currentID: status.currentID
                ) { index, itemID in
                    model.send(.selectSubtitle(index, itemID: itemID))
                }
                .equatable()
            }
            if hasVideo || status.queueCount > 0 {
                Button(role: .destructive) { confirmStop = true } label: {
                    // In a form, only the text takes the destructive color.
                    Label { Text("Stop playback") } icon: { Image(systemName: "stop.fill").foregroundStyle(.red) }
                }
                    .confirmationDialog("Stop playback on the TV?", isPresented: $confirmStop, titleVisibility: .visible) {
                        Button(status.queueCount == 0 ? "Stop" : "Stop and Clear Queue", role: .destructive) { model.send(.stop) }
                        Button("Cancel", role: .cancel) {}
                    } message: {
                        switch status.queueCount {
                        case 0: Text("This stops every stream on the TV.")
                        case 1: Text("This also clears the video in the TV queue.")
                        default: Text("This also clears all \(status.queueCount) videos in the TV queue.")
                        }
                    }
            }
        }
    }

    private var phaseIndicatorColor: Color {
        if status.isMultiview { return .blue }
        return switch phase {
        case .playing: .green
        case .loading, .buffering: .orange
        case .failed: .red
        default: .secondary
        }
    }

    /// Nil for a live stream, and for a length no slider can cover.
    private var duration: Double? { SeekBounds.range(duration: status.duration)?.upperBound }

    private var stateText: String {
        if status.isMultiview { return "Multiview: play and pause apply to every stream." }
        return switch phase {
        case .idle: status.queueCount > 0
            ? "Stopped. Retry the current video or choose one from the queue."
            : "Nothing is playing. Choose a video on your phone to start."
        case .loading: "Loading on the TV…"
        case .buffering: "Waiting for the network…"
        case .ended: "Finished"
        case .failed: "The TV could not play this video."
        case .playing where duration == nil: "Live"
        case .paused where duration == nil: "Live, paused"
        default: status.phase
        }
    }

    private func timeline(_ duration: Double) -> some View {
        let position = min(model.seek.displayedPosition, duration)
        let isSeeking = model.seek.isSeeking
        let remaining = max(0, duration - position)
        return VStack(spacing: 4) {
            Slider(
                value: Binding(get: { position }, set: { model.changeSeek(to: $0) }),
                in: 0...duration,
                onEditingChanged: { model.seekDragChanged(isDragging: $0) }
            )
            // The panel can close under a finger, and then the slider may not report the end of the drag.
            .onDisappear { model.seekDragChanged(isDragging: false) }
            .accessibilityLabel("Position")
            .accessibilityValue("\(Self.spoken(position)) of \(Self.spoken(duration))")
            HStack {
                Text(Self.clock(position))
                    .foregroundStyle(isSeeking ? Color.accentColor : Color.secondary)
                    .fontWeight(isSeeking ? .semibold : .regular)
                    .accessibilityLabel("Elapsed \(Self.spoken(position))")
                    .accessibilityIdentifier("tvElapsed")
                Spacer()
                Button {
                    showRemainingTime.toggle()
                } label: {
                    Text(showRemainingTime
                        ? RemoteSeekState.formatRemaining(position: position, duration: duration)
                        : Self.clock(duration))
                        .foregroundStyle(.secondary)
                }
                .buttonStyle(.plain)
                .accessibilityLabel(showRemainingTime
                    ? "Remaining \(Self.spoken(remaining))"
                    : "Total \(Self.spoken(duration))")
                .accessibilityHint("Toggles between remaining and total time")
                .accessibilityIdentifier("tvDuration")
            }
            .overlay {
                if isSeeking && !dynamicTypeSize.isAccessibilitySize {
                    Text(model.seek.isDragging ? "Scrubbing" : "Seeking…")
                        .font(.caption2.weight(.semibold))
                        .foregroundStyle(.tint)
                        .allowsHitTesting(false)
                        .accessibilityHidden(true)
                }
            }
            .font(.caption.monospacedDigit())
        }
    }

    private var transport: some View {
        HStack {
            if !status.isMultiview {
                control("Back 10 seconds", "gobackward.10") { model.skip(by: -10) }
                    .disabled(duration == nil)
                Spacer()
            }
            if !status.isMultiview && phase == .ended {
                control("Replay", "arrow.counterclockwise.circle.fill", size: playIconSize) {
                    model.send(.seek(0))
                    model.send(.play)
                }
            } else {
                control(isActive ? "Pause" : "Play", isActive ? "pause.circle.fill" : "play.circle.fill", size: playIconSize) {
                    model.send(isActive ? .pause : .play)
                }
            }
            if !status.isMultiview {
                Spacer()
                control("Forward 30 seconds", "goforward.30") { model.skip(by: 30) }
                    .disabled(duration == nil)
                Spacer()
                control("Next", "forward.end.fill") { model.send(.next) }
                    .disabled(!hasNext)
            }
        }
        .padding(.horizontal, 8)
        .padding(.vertical, 6)
        .frame(maxWidth: .infinity)
        .openScreenGlassSurface(in: Capsule(), includeLegacyRim: true)
        // Without a style of their own, all buttons in one form row act on a single tap.
        .buttonStyle(.borderless)
    }

    private func control(_ title: String, _ image: String, size: CGFloat? = nil, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Image(systemName: image)
                .font(size.map { Font.system(size: $0) } ?? .title2)
                .frame(minWidth: 44, minHeight: 44)
                .contentShape(.rect)
        }
        .accessibilityLabel(title)
    }

    nonisolated static func clock(_ seconds: Double) -> String {
        RemoteSeekState.formatClock(seconds)
    }

    nonisolated static func spoken(_ seconds: Double) -> String {
        guard seconds.isFinite, seconds > 0 else { return "0 seconds" }
        let clamped = min(seconds.rounded(.down), Double(Int.max / 2))
        let total = Int(clamped)
        let hours = total / 3600
        let minutes = (total % 3600) / 60
        let secs = total % 60
        var parts: [String] = []
        parts.reserveCapacity(3)
        if hours > 0 { parts.append(hours == 1 ? "1 hour" : "\(hours) hours") }
        if minutes > 0 { parts.append(minutes == 1 ? "1 minute" : "\(minutes) minutes") }
        if secs > 0 || parts.isEmpty { parts.append(secs == 1 ? "1 second" : "\(secs) seconds") }
        return parts.joined(separator: ", ")
    }
}

/// Isolated `Equatable` row so 1-second playback clock ticks do not rebuild the `Picker` menu while it is open.
private struct SubtitlePickerRow: View, Equatable {
    let tracks: [ReceiverSubtitleLabel]
    let selected: Int?
    let currentID: UUID?
    let onSelect: (Int?, UUID) -> Void

    nonisolated static func == (lhs: Self, rhs: Self) -> Bool {
        lhs.tracks == rhs.tracks && lhs.selected == rhs.selected && lhs.currentID == rhs.currentID
    }

    var body: some View {
        Picker("Subtitles on TV", selection: Binding(
            get: { selected },
            set: { index in
                if let id = currentID { onSelect(index, id) }
            }
        )) {
            Text("Off").tag(Int?.none)
            ForEach(Array(tracks.enumerated()), id: \.offset) { index, track in
                Text("\(track.label) (\(track.language))").tag(Int?.some(index))
            }
        }
    }
}
