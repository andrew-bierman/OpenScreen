import SwiftUI
import AVKit
import CastCore

struct PlaybackView: View {
    let playback: PlaybackController
    let onRediscover: (MediaCandidate) -> Void
    @Environment(\.dismiss) private var dismiss
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize
    @Environment(\.horizontalSizeClass) private var horizontalSizeClass
    @Environment(\.scenePhase) private var scenePhase
    @State private var containerWidth: CGFloat = 0
    @State private var showRemainingTime = false
    @State private var showingDiagnostics = false
    @State private var diagnosticsMonitor = PlaybackDiagnosticsMonitor()
    @ScaledMetric(relativeTo: .title2) private var playIconSize: CGFloat = 38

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
                ToolbarItem(placement: .topBarTrailing) {
                    Button("Playback Diagnostics", systemImage: "waveform.path.ecg") {
                        showingDiagnostics = true
                    }
                    .accessibilityIdentifier("playbackDiagnosticsButton")
                    .accessibilityLabel("Playback diagnostics")
                    .accessibilityHint("Inspects live buffering health, quality ladder, and redacted diagnostics")
                }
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
            .task {
                diagnosticsMonitor.attach(to: playback)
            }
            .onDisappear {
                diagnosticsMonitor.detach()
            }
            .onChange(of: playback.queue.current?.id) { _, _ in
                diagnosticsMonitor.syncSource(playback.queue.current)
            }
            .onChange(of: playback.qualityPreference) { previous, updated in
                diagnosticsMonitor.recordQualitySwitch(
                    from: previous,
                    to: updated,
                    variants: playback.orderedVariants
                )
            }
            .onChange(of: scenePhase) { _, phase in
                if phase != .active && playback.queue.current?.isPrivate == true {
                    playback.handlePiPEvent(.enterPrivateCover)
                }
            }
            .sheet(isPresented: $showingDiagnostics) {
                PlaybackDiagnosticsSheet(monitor: diagnosticsMonitor, playback: playback)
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
            Button("Previous Chapter") { playback.previousChapter() }
                .keyboardShortcut(.leftArrow, modifiers: .option)
            Button("Next Chapter") { playback.nextChapter() }
                .keyboardShortcut(.rightArrow, modifiers: .option)
            Button("Playback Diagnostics") { showingDiagnostics = true }
                .keyboardShortcut("d", modifiers: [.command, .shift])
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
        HStack(spacing: 8) {
            Circle()
                .fill(playback.isAtLiveEdge ? Color.red : Color.secondary)
                .frame(width: 8, height: 8)
                .accessibilityHidden(true)
            Text(playback.isAtLiveEdge
                 ? "Live"
                 : "Behind Live (\(LiveDVRWindow.formatBehindLive(playback.liveEdgeDistanceSeconds)))")
                .font(.subheadline.weight(.semibold))
                .monospacedDigit()
                .foregroundStyle(playback.isAtLiveEdge ? Color.red : Color.secondary)
        }
        .accessibilityElement(children: .combine)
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
                Text(Self.attributedSubtitle(spans: playback.activeSubtitleSpans, fallback: subtitle))
                    .font(.callout.weight(.semibold))
                    .foregroundStyle(.white)
                    .multilineTextAlignment(.center)
                    .padding(.horizontal, 14)
                    .padding(.vertical, 8)
                    .openScreenGlassSurface(
                        in: RoundedRectangle(cornerRadius: 10, style: .continuous),
                        tint: Color.black.opacity(0.68),
                        includeLegacyRim: true
                    )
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
            if showsPlaybackControls {
                Section("Playback Controls") {
                    TimelineView(.periodic(from: .now, by: 0.5)) { _ in
                        localTransportView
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
                    if playback.selectedSubtitleID != nil {
                        subtitleSyncRow
                    }
                    if let subtitleError = playback.subtitleError {
                        Label(subtitleError, systemImage: "exclamationmark.triangle.fill")
                            .font(.caption)
                            .foregroundStyle(.orange)
                            .accessibilityIdentifier("subtitleErrorLabel")
                            .accessibilityLabel("Subtitle warning: \(subtitleError)")
                    }
                }
            }
            if !playback.chapters.isEmpty {
                Section("Chapters (\(playback.chapters.count))") {
                    HStack(spacing: 12) {
                        Button("Previous Chapter", systemImage: "backward.end.fill") {
                            playback.previousChapter()
                        }
                        .buttonStyle(.bordered)
                        .controlSize(.small)
                        .accessibilityIdentifier("previousChapterButton")

                        Spacer()

                        Button("Next Chapter", systemImage: "forward.end.fill") {
                            playback.nextChapter()
                        }
                        .buttonStyle(.bordered)
                        .controlSize(.small)
                        .accessibilityIdentifier("nextChapterButton")
                    }
                    ForEach(playback.chapters) { chapter in
                        chapterRow(chapter)
                    }
                }
            }
            Section("Queue (\(playback.queue.items.count))") {
                if playback.queue.phase == .idle && playback.queue.current != nil {
                    Button("Play queue", systemImage: "play.fill", action: playback.retry)
                        .accessibilityHint("Starts playing the queued videos")
                }
                ForEach(Array(playback.queue.items.enumerated()), id: \.element.id) { offset, item in
                    queueRow(item, number: offset + 1)
                }
                if playback.queue.items.isEmpty {
                    Text("No videos queued").foregroundStyle(.secondary)
                }
            }
        }
    }

    private var showsPlaybackControls: Bool {
        guard playback.queue.current != nil, !playback.isLiveStream else { return false }
        switch playback.queue.phase {
        case .loading, .playing, .paused:
            return true
        case .idle, .disconnected, .failed:
            return false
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

    private func queueRow(_ item: MediaCandidate, number: Int) -> some View {
        let title = item.title.isEmpty ? "Video" : item.title
        let isCurrent = item.id == playback.queue.current?.id
        // A queue that has not started has a first video but nothing playing.
        let status: String? = !isCurrent ? nil : playback.queue.phase == .idle ? "Up next" : "Now playing"
        return HStack(alignment: .firstTextBaseline, spacing: 12) {
            Text("\(number)")
                .font(.caption.weight(.semibold).monospacedDigit())
                .foregroundStyle(isCurrent ? Color.white : Color.secondary)
                .frame(minWidth: 24, minHeight: 24)
                .background(
                    isCurrent ? Color.accentColor : Color.secondary.opacity(0.14),
                    in: Circle()
                )
                .accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 4) {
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

    private var localTransportView: some View {
        let isPlaying = playback.player.timeControlStatus != .paused
        let rawCurrent = playback.player.currentTime().seconds
        let current = rawCurrent.isFinite && rawCurrent > 0 ? rawCurrent : 0
        let rawDuration = playback.player.currentItem?.duration.seconds
        let duration: Double? = rawDuration.flatMap { $0.isFinite && $0 > 0 ? $0 : nil }
        let hasNext = playback.queue.items.count > 1

        return VStack(spacing: 10) {
            if let duration {
                let clampedPosition = min(current, duration)
                VStack(spacing: 4) {
                    ProgressView(value: clampedPosition, total: duration)
                        .tint(.accentColor)
                        .accessibilityHidden(true)
                    HStack {
                        Text(RemoteSeekState.formatClock(clampedPosition))
                            .foregroundStyle(.secondary)
                            .accessibilityLabel("Elapsed \(RemoteSeekState.formatClock(clampedPosition))")
                        Spacer()
                        Button {
                            showRemainingTime.toggle()
                        } label: {
                            Text(showRemainingTime
                                ? RemoteSeekState.formatRemaining(position: clampedPosition, duration: duration)
                                : RemoteSeekState.formatClock(duration))
                                .foregroundStyle(.secondary)
                        }
                        .buttonStyle(.borderless)
                        .accessibilityLabel(showRemainingTime ? "Remaining time" : "Total duration")
                        .accessibilityHint("Toggles between remaining and total time")
                    }
                    .font(.caption.monospacedDigit())
                }
            }

            HStack {
                Button {
                    playback.skip(by: -15)
                } label: {
                    Image(systemName: "gobackward.15")
                        .font(.title2)
                        .frame(minWidth: 44, minHeight: 44)
                        .contentShape(.rect)
                }
                .accessibilityLabel("Skip back 15 seconds")

                Spacer()

                Button {
                    togglePlayPause()
                } label: {
                    Image(systemName: isPlaying ? "pause.circle.fill" : "play.circle.fill")
                        .font(.system(size: playIconSize))
                        .frame(minWidth: 44, minHeight: 44)
                        .contentShape(.rect)
                }
                .accessibilityLabel(isPlaying ? "Pause" : "Play")

                Spacer()

                Button {
                    playback.skip(by: 15)
                } label: {
                    Image(systemName: "goforward.15")
                        .font(.title2)
                        .frame(minWidth: 44, minHeight: 44)
                        .contentShape(.rect)
                }
                .accessibilityLabel("Skip forward 15 seconds")

                Spacer()

                Button {
                    playback.skip()
                } label: {
                    Image(systemName: "forward.end.fill")
                        .font(.title2)
                        .frame(minWidth: 44, minHeight: 44)
                        .contentShape(.rect)
                }
                .disabled(!hasNext)
                .accessibilityLabel("Next queued video")
            }
            .padding(.horizontal, 8)
            .padding(.vertical, 6)
            .frame(maxWidth: .infinity)
            .openScreenGlassSurface(in: Capsule(), includeLegacyRim: true)
            .buttonStyle(.borderless)
        }
        .padding(.vertical, 2)
    }

    private var subtitleSyncRow: some View {
        let adjuster = playback.subtitleSyncAdjuster
        return ViewThatFits(in: .horizontal) {
            HStack(spacing: 8) {
                Label("Subtitle Sync", systemImage: "timer")
                    .font(.subheadline)
                Spacer()
                subtitleSyncControls(adjuster: adjuster)
            }
            VStack(alignment: .leading, spacing: 8) {
                Label("Subtitle Sync", systemImage: "timer")
                    .font(.subheadline)
                subtitleSyncControls(adjuster: adjuster)
            }
        }
        .accessibilityElement(children: .contain)
    }

    private func subtitleSyncControls(adjuster: SubtitleTimingAdjuster) -> some View {
        HStack(spacing: 6) {
            Button("-0.25s") {
                playback.stepSubtitleSync(by: -1)
            }
            .buttonStyle(.bordered)
            .controlSize(.small)
            .disabled(adjuster.offsetSeconds <= SubtitleTimingAdjuster.minOffset)
            .accessibilityIdentifier("subtitleSyncEarlierButton")
            .accessibilityLabel("Show subtitles 0.25 seconds earlier")

            Button(adjuster.formattedOffset) {
                playback.resetSubtitleSync()
            }
            .buttonStyle(.bordered)
            .controlSize(.small)
            .monospacedDigit()
            .disabled(adjuster.isZero)
            .accessibilityIdentifier("subtitleSyncResetButton")
            .accessibilityLabel("Subtitle sync offset \(adjuster.formattedOffset)")
            .accessibilityHint("Resets subtitle sync to zero")

            Button("+0.25s") {
                playback.stepSubtitleSync(by: 1)
            }
            .buttonStyle(.bordered)
            .controlSize(.small)
            .disabled(adjuster.offsetSeconds >= SubtitleTimingAdjuster.maxOffset)
            .accessibilityIdentifier("subtitleSyncLaterButton")
            .accessibilityLabel("Delay subtitles by 0.25 seconds")
        }
    }

    private static func attributedSubtitle(spans: [SubtitleSpan], fallback: String) -> AttributedString {
        guard !spans.isEmpty else { return AttributedString(fallback) }
        var combined = AttributedString()
        for span in spans {
            var segment = AttributedString(span.text)
            var intent: InlinePresentationIntent = []
            if span.style.contains(.bold) { intent.insert(.stronglyEmphasized) }
            if span.style.contains(.italic) { intent.insert(.emphasized) }
            if !intent.isEmpty {
                segment.inlinePresentationIntent = intent
            }
            if span.style.contains(.underline) {
                segment.underlineStyle = .single
            }
            combined.append(segment)
        }
        return combined.characters.isEmpty ? AttributedString(fallback) : combined
    }

    private static func rateLabel(for rate: Float) -> String {
        if rate == Float(Int(rate)) {
            return "\(Int(rate))×"
        }
        return "\(rate)×"
    }

    private func chapterRow(_ chapter: MediaChapter) -> some View {
        let isActive = playback.activeChapter?.id == chapter.id
        return Button {
            playback.jumpToChapter(chapter)
        } label: {
            HStack(spacing: 12) {
                Text("\(chapter.index + 1)")
                    .font(.caption.weight(.semibold).monospacedDigit())
                    .foregroundStyle(isActive ? Color.white : Color.secondary)
                    .frame(minWidth: 24, minHeight: 24)
                    .background(
                        isActive ? Color.accentColor : Color.secondary.opacity(0.14),
                        in: Circle()
                    )
                    .accessibilityHidden(true)
                Text(chapter.title)
                    .font(isActive ? .subheadline.weight(.semibold) : .subheadline)
                    .foregroundStyle(.primary)
                    .lineLimit(dynamicTypeSize.isAccessibilitySize ? nil : 2)
                Spacer()
                Text(RemoteSeekState.formatClock(chapter.startSeconds))
                    .font(.caption.monospacedDigit())
                    .foregroundStyle(.secondary)
            }
            .contentShape(.rect)
        }
        .buttonStyle(.plain)
        .accessibilityElement(children: .combine)
        .accessibilityLabel("\(chapter.index + 1), \(chapter.title), starts at \(RemoteSeekState.formatClock(chapter.startSeconds))")
        .accessibilityAddTraits(isActive ? .isSelected : [])
        .accessibilityIdentifier("chapterRow")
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
