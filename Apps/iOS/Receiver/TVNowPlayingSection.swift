import CastCore
import SwiftUI

/// Playback of the TV's current video: what it is, where it is, and the controls for it.
struct TVNowPlayingSection: View {
    let model: NativeReceiverModel
    let status: ReceiverStatus
    @State private var confirmStop = false
    @ScaledMetric(relativeTo: .title2) private var playIconSize: CGFloat = 40

    private var isMultiview: Bool { status.tiles != nil }
    private var hasVideo: Bool { status.currentID != nil || isMultiview }
    private var isActive: Bool {
        let phases = status.tiles?.map(\.phase) ?? [status.phase]
        return phases.contains { ["Playing", "Buffering", "Loading"].contains($0) }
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
                    Text(title.isEmpty ? "Video" : title).font(.headline).lineLimit(3)
                }
                Text(stateText).font(.subheadline).foregroundStyle(.secondary)
            }
            .accessibilityElement(children: .combine)
            .accessibilityIdentifier("tvPlaybackState")
            if let duration = status.duration, !isMultiview { timeline(duration) }
            if hasVideo { transport }
            if status.phase == "Failed" || status.queue == nil, !isMultiview, hasVideo {
                Button("Retry current source", systemImage: "arrow.clockwise") { model.send(.retryCurrent) }
            }
            if let tracks = status.subtitles, !tracks.isEmpty, model.supportsItemCommands, !isMultiview { subtitlePicker(tracks) }
            if hasVideo || status.queueCount > 0 {
                Button("Stop playback", systemImage: "stop.fill", role: .destructive) { confirmStop = true }
                    .confirmationDialog("Stop playback on the TV?", isPresented: $confirmStop, titleVisibility: .visible) {
                        Button("Stop and Clear Queue", role: .destructive) { model.send(.stop) }
                        Button("Cancel", role: .cancel) {}
                    } message: {
                        Text(status.queueCount == 1
                            ? "This also clears the video in the TV queue."
                            : "This also clears all \(status.queueCount) videos in the TV queue.")
                    }
            }
        }
    }

    private var stateText: String {
        if isMultiview { return "Multiview: play and pause apply to every stream." }
        return switch status.phase {
        case "Idle": status.queueCount > 0
            ? "Stopped. Retry the current video or choose one from the queue."
            : "Nothing is playing. Choose a video on your phone to start."
        case "Loading": "Loading on the TV…"
        case "Buffering": "Waiting for the network…"
        case "Ended": "Finished"
        case "Failed": "The TV could not play this video."
        case "Playing" where status.duration == nil: "Live"
        case "Paused" where status.duration == nil: "Live, paused"
        default: status.phase
        }
    }

    private func timeline(_ duration: Double) -> some View {
        let position = min(model.seek.displayedPosition, duration)
        return VStack(spacing: 4) {
            Slider(
                value: Binding(get: { position }, set: { model.dragSeek(to: $0) }),
                in: 0...duration,
                onEditingChanged: { isEditing in if !isEditing { model.endSeek() } }
            )
            .accessibilityLabel("Position")
            .accessibilityValue("\(Self.spoken(position)) of \(Self.spoken(duration))")
            HStack {
                Text(Self.clock(position)).accessibilityLabel("Elapsed \(Self.spoken(position))")
                    .accessibilityIdentifier("tvElapsed")
                Spacer()
                Text(Self.clock(duration)).accessibilityLabel("Total \(Self.spoken(duration))")
                    .accessibilityIdentifier("tvDuration")
            }
            .font(.caption.monospacedDigit())
            .foregroundStyle(.secondary)
        }
    }

    private var transport: some View {
        HStack {
            if !isMultiview {
                control("Back 10 seconds", "gobackward.10") { model.skip(by: -10) }
                    .disabled(status.duration == nil)
                Spacer()
            }
            if !isMultiview && status.phase == "Ended" {
                control("Replay", "arrow.counterclockwise.circle.fill", size: playIconSize) {
                    model.send(.seek(0))
                    model.send(.play)
                }
            } else {
                control(isActive ? "Pause" : "Play", isActive ? "pause.circle.fill" : "play.circle.fill", size: playIconSize) {
                    model.send(isActive ? .pause : .play)
                }
            }
            if !isMultiview {
                Spacer()
                control("Forward 30 seconds", "goforward.30") { model.skip(by: 30) }
                    .disabled(status.duration == nil)
                Spacer()
                control("Next", "forward.end.fill") { model.send(.next) }
                    .disabled(!hasNext)
            }
        }
        .frame(maxWidth: .infinity)
        // Without a style of their own, all buttons in one form row act on a single tap.
        .buttonStyle(.borderless)
    }

    private func control(_ title: String, _ image: String, size: CGFloat? = nil, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Image(systemName: image)
                .font(size.map { .system(size: $0) } ?? .title2)
                .frame(minWidth: 44, minHeight: 44)
                .contentShape(.rect)
        }
        .accessibilityLabel(title)
    }

    private func subtitlePicker(_ tracks: [ReceiverSubtitleLabel]) -> some View {
        Picker("Subtitles on TV", selection: Binding(
            get: { status.selectedSubtitle },
            set: { model.send(.selectSubtitle($0)) }
        )) {
            Text("Off").tag(Int?.none)
            ForEach(Array(tracks.enumerated()), id: \.offset) { index, track in
                Text("\(track.label) (\(track.language))").tag(Int?.some(index))
            }
        }
    }

    static func clock(_ seconds: Double) -> String {
        Duration.seconds(seconds.rounded(.down))
            .formatted(.time(pattern: seconds >= 3600 ? .hourMinuteSecond : .minuteSecond))
    }

    static func spoken(_ seconds: Double) -> String {
        Duration.seconds(seconds.rounded(.down))
            .formatted(.units(allowed: [.hours, .minutes, .seconds], width: .wide))
    }
}
