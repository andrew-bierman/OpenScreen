import SwiftUI
import AVKit
import CastCore

struct PlaybackView: View {
    let playback: PlaybackController
    let onRediscover: (MediaCandidate) -> Void
    @Environment(\.dismiss) private var dismiss
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize
    @Environment(\.horizontalSizeClass) private var horizontalSizeClass
    @State private var containerWidth: CGFloat = 0

    var body: some View {
        NavigationStack {
            // One player identity in both layouts, so rotation or folding does not rebuild it mid-video.
            Group {
                #if os(iOS) && compiler(>=6.4)
                if #available(iOS 27.1, *) {
                    ArrangementView {
                        videoPlayer
                            .frame(maxWidth: .infinity, maxHeight: isRegular ? .infinity : nil)
                            // Black must not reach under the navigation bar, where it hides the title in light mode.
                            .background(Color.black, ignoresSafeAreaEdges: [.horizontal, .bottom])
                            .splitArrangementFixedLayoutSize(horizontal: false, vertical: !isRegular)
                    } secondary: {
                        controlsAndQueueList
                            // Leave maxWidth uncapped so a fold-aligned split on iPhone Duo can align to the hinge.
                            .splitArrangementLayoutSize(
                                minWidth: AdaptiveLayout.minimumSideColumnWidth,
                                idealWidth: AdaptiveLayout.sideColumnWidth(containerWidth: containerWidth),
                                maxWidth: nil,
                                minHeight: nil,
                                idealHeight: nil,
                                maxHeight: nil
                            )
                    }
                    .arrangementViewStyle(isRegular ? .split : .split.axes(.vertical))
                } else {
                    fallbackLayout
                }
                #else
                fallbackLayout
                #endif
            }
            .onGeometryChange(for: CGFloat.self) { $0.size.width } action: { containerWidth = $0 }
            .navigationTitle("Now Playing")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    DoneToolbarButton { dismiss() }
                        .accessibilityHint("Closes Now Playing")
                }
                // Opposite Done, so the two are not mistaken for each other.
                ToolbarItem(placement: .topBarLeading) {
                    Button("Stop", systemImage: "stop.fill", role: .destructive) {
                        playback.stop()
                        dismiss()
                    }
                    .accessibilityIdentifier("Stop")
                    .accessibilityLabel("Stop playback")
                    .accessibilityHint("Stops playback and closes Now Playing")
                }
            }
        }
        .background { keyboardShortcutButtons }
    }

    private var keyboardShortcutButtons: some View {
        Group {
            Button("Play or Pause") { togglePlayPause() }
                .keyboardShortcut(.space, modifiers: [])
            Button("Skip Back 15 Seconds") { playback.skip(by: -15) }
                .keyboardShortcut(.leftArrow, modifiers: [])
            Button("Skip Forward 15 Seconds") { playback.skip(by: 15) }
                .keyboardShortcut(.rightArrow, modifiers: [])
            Button("Close Now Playing") { dismiss() }
                .keyboardShortcut(.escape, modifiers: [])
        }
        .frame(width: 0, height: 0)
        .opacity(0.001)
        .allowsHitTesting(false)
        .accessibilityHidden(true)
    }

    private func togglePlayPause() {
        if playback.player.timeControlStatus == .paused {
            playback.player.play()
            if playback.playbackRate != 1.0 {
                playback.player.rate = playback.playbackRate
            }
        } else {
            playback.player.pause()
        }
    }

    private var liveStatusLabel: some View {
        Label(
            playback.isAtLiveEdge ? "Live" : "Behind Live",
            systemImage: "dot.radiowaves.left.and.right"
        )
        .foregroundStyle(playback.isAtLiveEdge ? .red : .secondary)
    }

    private var jumpToLiveButton: some View {
        Button("Jump to Live") {
            playback.jumpToLive()
        }
        .buttonStyle(.borderedProminent)
        .disabled(playback.isAtLiveEdge)
        .accessibilityIdentifier("jumpToLiveButton")
        .accessibilityLabel("Jump to Live")
        .accessibilityHint("Seeks to the live edge of the stream")
    }

    /// Side by side needs room for both columns, so a narrow regular-width window stacks like a phone.
    private var isRegular: Bool {
        AdaptiveLayout.usesSideBySide(containerWidth: containerWidth, isRegularWidth: horizontalSizeClass == .regular)
    }
    private var layout: AnyLayout {
        isRegular ? AnyLayout(HStackLayout(spacing: 0)) : AnyLayout(VStackLayout(spacing: 0))
    }

    private var fallbackLayout: some View {
        layout {
            videoPlayer
                .frame(maxWidth: .infinity, maxHeight: isRegular ? .infinity : nil)
                // Black must not reach under the navigation bar, where it hides the title in light mode.
                .background(Color.black, ignoresSafeAreaEdges: [.horizontal, .bottom])
            if isRegular { Divider() }
            controlsAndQueueList
                .frame(minWidth: isRegular ? AdaptiveLayout.minimumSideColumnWidth : nil, idealWidth: isRegular ? AdaptiveLayout.sideColumnWidth(containerWidth: containerWidth) : nil, maxWidth: isRegular ? AdaptiveLayout.maximumSideColumnWidth : .infinity)
        }
    }

    private var videoPlayer: some View {
        ZStack(alignment: .bottom) {
            VideoPlayer(player: playback.player)
                .aspectRatio(16 / 9, contentMode: .fit)
                .background(Color.black, ignoresSafeAreaEdges: [])
            if let subtitle = playback.activeSubtitleText {
                Text(subtitle)
                    .font(.callout.weight(.semibold))
                    .foregroundStyle(.white)
                    .multilineTextAlignment(.center)
                    .padding(.horizontal, 12)
                    .padding(.vertical, 6)
                    .background(Color.black.opacity(0.75), in: RoundedRectangle(cornerRadius: 8))
                    .padding(.bottom, 16)
                    .accessibilityIdentifier("localSubtitleOverlay")
            }
        }
    }

    private var qualityOptions: [SteadyPicker<HLSQualityPreference>.Option] {
        [.init(label: "Auto", value: .auto)] + playback.orderedVariants.map { variant -> SteadyPicker<HLSQualityPreference>.Option in
            let preference = HLSQualityPreference.exact(variantID: variant.id)
            let label = HLSQualitySelection(variant: variant, preference: preference, isFallback: false).label
            return .init(label: label, value: preference)
        }
    }

    private var subtitleOptions: [SteadyPicker<String>.Option] {
        [.init(label: "Off", value: "")] + playback.availableSubtitles.map { track -> SteadyPicker<String>.Option in
            .init(label: "\(track.label) (\(track.language))", value: track.id)
        }
    }

    private var controlsAndQueueList: some View {
        List {
            Section {
                #if DEBUG
                // UI tests read the position here to tell playback from an open player.
                TimelineView(.periodic(from: .now, by: 0.5)) { _ in
                    destinationRow
                        .accessibilityValue(Text(verbatim: "\(playback.destination) \(playback.player.currentTime().seconds * 1000)"))
                        .accessibilityIdentifier("localPlayback")
                }
                #else
                destinationRow.accessibilityValue(playback.destination)
                #endif

                ViewThatFits(in: .horizontal) {
                    HStack {
                        Label("Choose an AirPlay TV", systemImage: "airplayvideo")
                        Spacer()
                        RoutePicker().frame(width: 60, height: 44)
                    }
                    VStack(alignment: .leading, spacing: 8) {
                        Label("Choose an AirPlay TV", systemImage: "airplayvideo")
                        RoutePicker().frame(minWidth: 60, minHeight: 44, alignment: .leading)
                    }
                }
            } footer: {
                Text("AirPlay uses the system player. Keep this phone available; native OpenScreen receivers fetch the stream themselves.")
            }
            if playback.isLiveStream, let window = playback.liveSeekWindow, window.supportsDVR {
                Section("Live Stream") {
                    ViewThatFits(in: .horizontal) {
                        HStack {
                            liveStatusLabel
                            Spacer()
                            jumpToLiveButton
                        }
                        VStack(alignment: .leading, spacing: 8) {
                            liveStatusLabel
                            jumpToLiveButton
                        }
                    }
                }
            }
            if playback.queue.current != nil && !playback.isLiveStream {
                Section("Playback Controls") {
                    ViewThatFits(in: .horizontal) {
                        HStack(spacing: 12) {
                            skipButtons
                        }
                        VStack(spacing: 8) {
                            skipButtons
                        }
                    }
                    Picker("Speed", selection: Binding(
                        get: { playback.playbackRate },
                        set: { playback.setPlaybackRate($0) }
                    )) {
                        ForEach(PlaybackController.supportedPlaybackRates, id: \.self) { rate in
                            Text(Self.rateLabel(for: rate)).tag(rate)
                        }
                    }
                    .accessibilityIdentifier("playbackSpeedPicker")
                    .accessibilityLabel("Playback speed")
                }
            }
            if !playback.orderedVariants.isEmpty {
                Section("Video Quality") {
                    SteadyPicker(
                        title: "Quality",
                        options: qualityOptions,
                        selection: playback.qualityPreference,
                        onSelect: { [playback] in playback.selectQuality($0) }
                    )
                    .equatable()
                    .accessibilityIdentifier("hlsQualityPicker")
                    .accessibilityLabel("Video quality")
                    .accessibilityHint("Selects the HLS stream resolution or adaptive quality")
                }
            }
            if !playback.availableSubtitles.isEmpty {
                Section("Subtitles") {
                    SteadyPicker(
                        title: "Subtitle track",
                        options: subtitleOptions,
                        selection: playback.selectedSubtitleID ?? "",
                        onSelect: { [playback] in playback.selectSubtitle($0.isEmpty ? nil : $0) }
                    )
                    .equatable()
                    if let subtitleError = playback.subtitleError {
                        Label(subtitleError, systemImage: "exclamationmark.triangle.fill")
                            .font(.caption)
                            .foregroundStyle(.orange)
                            .accessibilityIdentifier("subtitleErrorLabel")
                            .accessibilityLabel("Subtitle warning: \(subtitleError)")
                    }
                }
            }
            if let message = playback.message {
                Section("Playback needs attention") {
                    Label(message, systemImage: "exclamationmark.triangle.fill")
                        .foregroundStyle(.orange)
                        .accessibilityLabel("Playback warning: \(message)")
                    if playback.queue.current != nil {
                        Button("Find on page again", systemImage: "globe") {
                            guard let source = playback.beginRediscovery() else { return }
                            dismiss()
                            onRediscover(source)
                        }
                        .accessibilityHint("Reopens the video's page and keeps the rest of the queue")
                    }
                    Button("Retry source", systemImage: "arrow.clockwise", action: playback.retry)
                        .accessibilityHint("Retries loading the current video")
                    Button("Skip source", systemImage: "forward.end", action: playback.skip)
                        .accessibilityHint("Skips to the next video in the queue")
                }
            }
            Section("Queue (\(playback.queue.items.count))") {
                if playback.queue.phase == .idle && playback.queue.current != nil {
                    Button("Play queue", systemImage: "play.fill", action: playback.retry)
                        .accessibilityHint("Starts playing the queued videos")
                }
                ForEach(playback.queue.items) { item in
                    queueRow(item)
                }
                if playback.queue.items.isEmpty {
                    Text("No videos queued").foregroundStyle(.secondary)
                }
            }
        }
    }

    private var destinationRow: some View {
        LabeledContent {
            Text(playback.destination)
                .foregroundStyle(.secondary)
        } label: {
            Label("Playing on", systemImage: "play.tv")
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("Playing on")
        .accessibilityHint("Shows the current playback destination")
    }

    private func queueRow(_ item: MediaCandidate) -> some View {
        let title = item.title.isEmpty ? "Video" : item.title
        let isCurrent = item.id == playback.queue.current?.id
        // A queue that has not started has a first video but nothing playing.
        let status: String? = !isCurrent ? nil : playback.queue.phase == .idle ? "Up next" : "Now playing"
        return VStack(alignment: .leading, spacing: 4) {
            if let status {
                Label(status, systemImage: "play.fill")
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(.tint)
            }
            Text(title)
                .font(.headline)
                .lineLimit(dynamicTypeSize.isAccessibilitySize ? nil : 2)
                .fixedSize(horizontal: false, vertical: true)
            ViewThatFits(in: .horizontal) {
                HStack(spacing: 6) {
                    queueQualityBadge(for: item)
                    Text(item.safeDescription)
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .lineLimit(dynamicTypeSize.isAccessibilitySize ? nil : 1)
                }
                VStack(alignment: .leading, spacing: 4) {
                    queueQualityBadge(for: item)
                    Text(item.safeDescription)
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .lineLimit(dynamicTypeSize.isAccessibilitySize ? nil : 2)
                }
            }
        }
        .padding(.vertical, 2)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel([status, title, item.qualityLabel, item.safeDescription].compactMap(\.self).joined(separator: ", "))
        .accessibilityAddTraits(isCurrent ? .isSelected : [])
        .accessibilityIdentifier("queueRow")
        .accessibilityAction(named: "Remove from queue") { playback.remove(id: item.id) }
        .swipeActions {
            Button("Remove", role: .destructive) { playback.remove(id: item.id) }
                .accessibilityLabel("Remove \(title) from queue")
        }
    }

    @ViewBuilder
    private var skipButtons: some View {
        Button("Back 15s", systemImage: "gobackward.15") {
            playback.skip(by: -15)
        }
        .buttonStyle(.bordered)
        .frame(maxWidth: .infinity)
        .accessibilityLabel("Skip back 15 seconds")
        Button("Forward 15s", systemImage: "goforward.15") {
            playback.skip(by: 15)
        }
        .buttonStyle(.bordered)
        .frame(maxWidth: .infinity)
        .accessibilityLabel("Skip forward 15 seconds")
    }

    private static func rateLabel(for rate: Float) -> String {
        if rate == Float(Int(rate)) {
            return "\(Int(rate))×"
        }
        return "\(rate)×"
    }

    private func queueQualityBadge(for item: MediaCandidate) -> some View {
        Text(item.qualityLabel)
            .font(.caption.weight(.semibold))
            .padding(.horizontal, 7)
            .padding(.vertical, 2)
            .background(Color.accentColor.opacity(0.14), in: Capsule())
            .foregroundStyle(.tint)
    }
}
