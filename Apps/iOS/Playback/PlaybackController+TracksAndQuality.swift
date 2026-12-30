import AVFoundation
import CastCore

extension PlaybackController {
    func selectQuality(_ preference: HLSQualityPreference) {
        guard let source = queue.current, source.kind == .hls else { return }
        qualityPreference = preference
        let targetURL = activePlaybackURL(for: source)
        if let currentAsset = player.currentItem?.asset as? AVURLAsset, currentAsset.url == targetURL {
            return
        }
        message = nil
        queue.setPhase(.loading)
        let wasPlaying = player.timeControlStatus != .paused
        let currentTime = pendingResumeTime ?? player.currentTime()
        let resumeAt: CMTime? = (!isLiveStream && currentTime.isValid && currentTime.isNumeric && currentTime.seconds > 0) ? currentTime : nil
        start(targetURL, resumeAt: resumeAt, shouldPlay: wasPlaying)
        recovery.watch(player, stallAfter: stallAfter) { [weak self] in
            guard let self else { return }
            self.reloadAfterStall(targetURL)
        }
    }

    func jumpToLive() {
        updateLiveState()
        guard isLiveStream, let window = liveSeekWindow else { return }
        let target = CMTime(seconds: window.liveEdgeTarget, preferredTimescale: 600)
        isAtLiveEdge = true
        player.seek(to: target, toleranceBefore: .zero, toleranceAfter: .zero) { [weak self] _ in
            Task { @MainActor in
                self?.updateLiveState()
            }
        }
        if player.timeControlStatus == .paused {
            player.play()
        }
    }

    func reloadAfterStall(_ url: URL) {
        let currentTime = pendingResumeTime ?? player.currentTime()
        let resumeAt: CMTime? = (!isLiveStream && currentTime.isValid && currentTime.isNumeric && currentTime.seconds > 0) ? currentTime : nil
        start(url, resumeAt: resumeAt, shouldPlay: player.timeControlStatus != .paused)
    }

    func activePlaybackURL(for source: MediaCandidate) -> URL {
        switch qualityPreference {
        case .auto:
            return source.url
        default:
            return PlaybackQualityPolicy.selectVariant(from: orderedVariants, preference: qualityPreference)?.variant.url ?? source.url
        }
    }

    func loadHLSVariants(for source: MediaCandidate) {
        manifestTask?.cancel()
        guard SafeURL.isNetworkMedia(source.url) else { return }
        let sourceID = source.id
        let sourceURL = source.url
        let allowCache = !source.isPrivate
        manifestTask = Task { [weak self] in
            let variants = await HLSManifest.fetchVariants(from: sourceURL, allowCache: allowCache)
            let ordered = PlaybackQualityPolicy.orderedVariants(variants)
            guard !Task.isCancelled, let self, self.queue.current?.id == sourceID else { return }
            self.orderedVariants = ordered
        }
    }

    func resetQualityAndLiveState() {
        manifestTask?.cancel()
        manifestTask = nil
        if !orderedVariants.isEmpty { orderedVariants = [] }
        if qualityPreference != .auto { qualityPreference = .auto }
        if liveSeekWindow != nil { liveSeekWindow = nil }
        if isLiveStream { isLiveStream = false }
        if !isAtLiveEdge { isAtLiveEdge = true }
        pendingResumeTime = nil
    }

    func updateLiveState() {
        guard let item = player.currentItem else {
            if isLiveStream { isLiveStream = false }
            if liveSeekWindow != nil { liveSeekWindow = nil }
            if !isAtLiveEdge { isAtLiveEdge = true }
            return
        }
        guard item.status == .readyToPlay else { return }
        guard item.duration.isIndefinite else {
            if isLiveStream { isLiveStream = false }
            if liveSeekWindow != nil { liveSeekWindow = nil }
            if !isAtLiveEdge { isAtLiveEdge = true }
            return
        }
        if !isLiveStream { isLiveStream = true }
        if let range = item.seekableTimeRanges.last?.timeRangeValue {
            let start = range.start.seconds
            let duration = range.duration.seconds
            if start.isFinite, duration.isFinite {
                let tolerance = duration > 0 ? min(15, max(2, duration * 0.25)) : 0
                if let window = LiveSeekWindow(start: max(0, start), end: max(0, start) + max(0, duration), liveEdgeTolerance: tolerance) {
                    if liveSeekWindow != window { liveSeekWindow = window }
                    let currentSeconds = player.currentTime().seconds
                    let atEdge = currentSeconds.isFinite ? window.isAtLiveEdge(currentSeconds) : true
                    let distance = currentSeconds.isFinite ? (window.distanceFromLiveEdge(currentSeconds) ?? 0) : 0
                    let roundedDistance = atEdge ? 0 : distance.rounded()
                    if isAtLiveEdge != atEdge { isAtLiveEdge = atEdge }
                    if liveEdgeDistanceSeconds != roundedDistance { liveEdgeDistanceSeconds = roundedDistance }
                    return
                }
            }
        }
        if liveSeekWindow != nil { liveSeekWindow = nil }
        if !isAtLiveEdge { isAtLiveEdge = true }
        if liveEdgeDistanceSeconds != 0 { liveEdgeDistanceSeconds = 0 }
    }

    func ensureTimeObserver() {
        guard timeObserver == nil else { return }
        let interval = CMTime(seconds: 0.25, preferredTimescale: 600)
        timeObserver = player.addPeriodicTimeObserver(forInterval: interval, queue: .main) { [weak self] time in
            MainActor.assumeIsolated {
                guard let self else { return }
                let seconds = time.seconds
                self.updateActiveSubtitle(at: seconds)
                self.updateActiveChapter(at: seconds)
                if self.player.currentItem?.duration.isIndefinite == true {
                    self.updateLiveState()
                }
            }
        }
    }

    func updateActiveSubtitle(at seconds: Double) {
        guard !subtitleTimeline.isEmpty || activeSubtitleText != nil else { return }
        let nextRaw = subtitleTimeline.isEmpty
            ? nil
            : subtitleSyncAdjuster.activeCueText(at: seconds, in: subtitleTimeline)
        if activeSubtitleText != nextRaw {
            activeSubtitleText = nextRaw
            activeSubtitleSpans = nextRaw.map(WebVTTStyleParser.parseSpans(from:)) ?? []
        }
    }

    func stepSubtitleSync(by steps: Int) {
        var next = subtitleSyncAdjuster
        next.step(by: steps)
        guard next != subtitleSyncAdjuster else { return }
        subtitleSyncAdjuster = next
        updateActiveSubtitle(at: player.currentTime().seconds)
    }

    func resetSubtitleSync() {
        guard !subtitleSyncAdjuster.isZero else { return }
        subtitleSyncAdjuster.reset()
        updateActiveSubtitle(at: player.currentTime().seconds)
    }

    func selectSubtitle(_ id: String?) {
        if selectedSubtitleID != id { selectedSubtitleID = id }
        if subtitleError != nil { subtitleError = nil }
        clearSubtitles()
        guard let id, let track = availableSubtitles.first(where: { $0.id == id }) else { return }
        ensureTimeObserver()
        subtitleTask = Task { [weak self] in
            do {
                let text = try await SubtitleSource.text(from: track.url)
                let cues = try SubtitleConverter.cues(from: text, format: track.format)
                let timeline = SubtitleTimeline(cues: cues)
                guard !Task.isCancelled, let self, self.selectedSubtitleID == id else { return }
                self.applySubtitleTrack(cues: cues, timeline: timeline)
                self.updateActiveSubtitle(at: self.player.currentTime().seconds)
            } catch {
                guard !Task.isCancelled, let self, self.selectedSubtitleID == id else { return }
                self.selectedSubtitleID = nil
                self.subtitleError = "Subtitles could not be loaded for this track."
            }
        }
    }

    func clearSubtitles() {
        subtitleTask?.cancel()
        subtitleTask = nil
        applySubtitleTrack(cues: [], timeline: SubtitleTimeline(cues: []))
        if activeSubtitleText != nil { activeSubtitleText = nil }
        if !activeSubtitleSpans.isEmpty { activeSubtitleSpans = [] }
    }

    func removeTimeObserver() {
        if let timeObserver {
            player.removeTimeObserver(timeObserver)
            self.timeObserver = nil
        }
    }
}
