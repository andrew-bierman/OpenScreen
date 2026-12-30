import AVFoundation
import CastCore
import Observation

@MainActor @Observable
final class PlaybackController {
    let player = AVPlayer()
    var queue = PlaybackQueue()
    var message: String?
    var availableSubtitles: [SubtitleTrack] = []
    var selectedSubtitleID: String?
    var activeSubtitleText: String?
    var activeSubtitleSpans: [SubtitleSpan] = []
    var subtitleSyncAdjuster = SubtitleTimingAdjuster()
    var subtitleError: String?
    var chapters: [MediaChapter] = []
    var activeChapter: MediaChapter?
    private(set) var pipState = PiPTransitionState()
    var orderedVariants: [HLSVariant] = []
    var qualityPreference: HLSQualityPreference = .auto
    var liveSeekWindow: LiveSeekWindow?
    var isLiveStream: Bool = false
    var isAtLiveEdge: Bool = true
    var liveEdgeDistanceSeconds: TimeInterval = 0
    var playbackRate: Float = 1.0
    static let supportedPlaybackRates: [Float] = [0.5, 1.0, 1.25, 1.5, 2.0]
    @ObservationIgnored private var statusObservation: NSKeyValueObservation?
    @ObservationIgnored private var seekableRangesObservation: NSKeyValueObservation?
    @ObservationIgnored private var routeObservation: NSKeyValueObservation?
    @ObservationIgnored private var endTask: Task<Void, Never>?
    @ObservationIgnored private var failTask: Task<Void, Never>?
    @ObservationIgnored var manifestTask: Task<Void, Never>?
    @ObservationIgnored let recovery = StalledLoadRecovery()
    @ObservationIgnored let stallAfter: Duration
    @ObservationIgnored var subtitleCues: [SubtitleCue] = [] {
        didSet {
            guard !isApplyingPrebuiltSubtitleTimeline else { return }
            subtitleTimeline = SubtitleTimeline(cues: subtitleCues)
        }
    }
    @ObservationIgnored var subtitleTimeline = SubtitleTimeline(cues: [])
    @ObservationIgnored private var isApplyingPrebuiltSubtitleTimeline = false

    func applySubtitleTrack(cues: [SubtitleCue], timeline: SubtitleTimeline) {
        isApplyingPrebuiltSubtitleTimeline = true
        subtitleCues = cues
        subtitleTimeline = timeline
        isApplyingPrebuiltSubtitleTimeline = false
    }
    @ObservationIgnored var subtitleTask: Task<Void, Never>?
    @ObservationIgnored var timeObserver: Any?
    @ObservationIgnored var pendingResumeTime: CMTime?
    @ObservationIgnored private var audioSessionConfigured = false
    @ObservationIgnored private var pendingSkipTarget: (target: Double, setAt: ContinuousClock.Instant)?
    @ObservationIgnored private var skipGeneration = 0
    @ObservationIgnored private let queueStore: PlaybackQueueStore
    /// The failed item the person went back to its page to find again.
    @ObservationIgnored private var rediscovering: MediaCandidate?
    var destination: String { player.isExternalPlaybackActive ? "AirPlay" : "This iPhone or iPad" }

    init(
        stallAfter: Duration = .seconds(10),
        queueStore: PlaybackQueueStore = .defaultStore
    ) {
        self.stallAfter = stallAfter
        self.queueStore = queueStore
        player.allowsExternalPlayback = true
        let restored = queueStore.restore()
        for item in restored.items {
            queue.enqueue(item)
        }
        routeObservation = player.observe(\.isExternalPlaybackActive) { [weak self] player, _ in
            let isExternal = player.isExternalPlaybackActive
            Task { @MainActor in
                guard let self else { return }
                self.message = nil
                if isExternal {
                    self.handlePiPEvent(.beginReceiverHandoff)
                    self.handlePiPEvent(.completeReceiverHandoff)
                }
            }
        }
    }

    func enqueue(_ source: MediaCandidate) {
        queue.enqueue(source)
        queueStore.save(queue)
    }

    func play(_ source: MediaCandidate) {
        guard ReceiverCapabilities.appleTV.supports(source.kind) || source.kind == .unknown else {
            message = "This format is not supported by the Apple player. Keep using the website player."; return
        }
        if let failed = rediscovering, failed == queue.current, failed.pageURL == source.pageURL, failed.isPrivate == source.isPrivate {
            queue.replaceCurrent(with: source)
        } else {
            queue.clear(); queue.enqueue(source)
        }
        queueStore.save(queue)
        loadCurrent()
    }

    /// Returns the current source so its page can be reopened. The next source played from that page
    /// takes its place in the queue.
    func beginRediscovery() -> MediaCandidate? {
        rediscovering = queue.current
        return rediscovering
    }

    func loadCurrent() {
        guard let source = queue.current else { stop(); return }
        message = nil
        rediscovering = nil
        pendingSkipTarget = nil
        skipGeneration += 1
        resetQualityAndLiveState()
        clearChapters()
        queue.setPhase(.loading)
        if !audioSessionConfigured {
            do {
                try AVAudioSession.sharedInstance().setCategory(.playback, mode: .moviePlayback)
                try AVAudioSession.sharedInstance().setActive(true)
                audioSessionConfigured = true
            } catch { message = "Audio playback could not start. Try again." }
        }
        start(source.url)
        availableSubtitles = source.subtitles
        selectSubtitle(source.subtitles.first?.id)
        if source.kind == .hls {
            loadHLSVariants(for: source)
        }
        recovery.watch(player, stallAfter: stallAfter) { [weak self] in
            guard let self else { return }
            self.reloadAfterStall(self.activePlaybackURL(for: source))
        }
    }

    func start(_ url: URL, resumeAt: CMTime? = nil, shouldPlay: Bool = true) {
        let item = AVPlayerItem(url: DemoMedia.playbackURL(for: url))
        pendingResumeTime = resumeAt
        pendingSkipTarget = nil
        skipGeneration += 1
        statusObservation = item.observe(\.status, options: [.new, .initial]) { [weak self] item, _ in
            let state = item.status
            Task { @MainActor in
                guard let self, self.player.currentItem === item else { return }
                if state == .failed { self.failed() }
                if state == .readyToPlay {
                    if let target = self.pendingResumeTime {
                        self.pendingResumeTime = nil
                        if target.isValid, target.isNumeric, target.seconds > 0 {
                            let duration = item.duration
                            let clamped = (duration.isNumeric && duration.seconds > 0) ? min(target, duration) : target
                            await item.seek(to: clamped, toleranceBefore: .zero, toleranceAfter: .zero)
                            guard self.player.currentItem === item else { return }
                        }
                    }
                    self.queue.setPhase(shouldPlay ? .playing : .paused)
                    self.updateLiveState()
                    if shouldPlay && self.player.timeControlStatus == .paused {
                        self.player.play()
                        if self.playbackRate != 1.0 {
                            self.player.rate = self.playbackRate
                        }
                    }
                }
            }
        }
        seekableRangesObservation = item.observe(\.seekableTimeRanges, options: [.new, .initial]) { [weak self] item, _ in
            Task { @MainActor in
                guard let self, self.player.currentItem === item else { return }
                self.updateLiveState()
            }
        }
        endTask?.cancel(); failTask?.cancel()
        endTask = Task { [weak self] in
            for await notice in NotificationCenter.default.notifications(named: .AVPlayerItemDidPlayToEndTime, object: item) {
                guard !Task.isCancelled, let self, let ended = notice.object as? AVPlayerItem, self.player.currentItem === ended else { continue }
                self.queue.finishCurrent()
                self.queueStore.save(self.queue)
                self.loadCurrent()
            }
        }
        failTask = Task { [weak self] in
            for await _ in NotificationCenter.default.notifications(named: .AVPlayerItemFailedToPlayToEndTime, object: item) {
                guard !Task.isCancelled else { return }; self?.failed()
            }
        }
        ensureTimeObserver()
        player.replaceCurrentItem(with: item)
        if !shouldPlay || resumeAt != nil {
            player.pause()
        } else {
            player.play()
            if playbackRate != 1.0 {
                player.rate = playbackRate
            }
        }
    }

    func setPlaybackRate(_ rate: Float) {
        let clamped = Self.supportedPlaybackRates.contains(rate) ? rate : 1.0
        if playbackRate != clamped {
            playbackRate = clamped
        }
        if player.timeControlStatus == .playing, player.rate != clamped {
            player.rate = clamped
        }
    }

    func skip(by delta: Double) {
        guard !isLiveStream, let item = player.currentItem, delta.isFinite else { return }
        let now = ContinuousClock.now
        let current = player.currentTime().seconds
        let safeCurrent = current.isFinite && current > 0 ? current : 0
        let base: Double
        if let pending = pendingSkipTarget, now - pending.setAt < .seconds(2) {
            base = pending.target
        } else {
            base = safeCurrent
        }
        let rawDuration = item.duration.seconds
        let duration: Double? = (rawDuration.isFinite && rawDuration > 0) ? rawDuration : nil
        let target = SeekBounds.clamped(base + delta, duration: duration)
        pendingSkipTarget = (target: target, setAt: now)
        skipGeneration += 1
        let generation = skipGeneration
        updateActiveSubtitle(at: target)
        updateActiveChapter(at: target)
        player.seek(to: CMTime(seconds: target, preferredTimescale: 600), toleranceBefore: .zero, toleranceAfter: .zero) { [weak self] finished in
            Task { @MainActor in
                guard let self, self.skipGeneration == generation else { return }
                if finished { self.pendingSkipTarget = nil }
                let nowSeconds = self.player.currentTime().seconds
                self.updateActiveSubtitle(at: nowSeconds)
                self.updateActiveChapter(at: nowSeconds)
            }
        }
    }

    func loadChapters(from payload: String, totalDuration: TimeInterval? = nil) {
        let parsed = ChapterMarkerParser.parse(payload, totalDuration: totalDuration)
        chapters = parsed
        updateActiveChapter(at: player.currentTime().seconds)
    }

    func clearChapters() {
        if !chapters.isEmpty { chapters = [] }
        if activeChapter != nil { activeChapter = nil }
    }

    func updateActiveChapter(at seconds: Double) {
        guard !chapters.isEmpty || activeChapter != nil else { return }
        let next = ChapterMarkerParser.activeChapter(at: seconds, in: chapters)
        if activeChapter != next {
            activeChapter = next
        }
    }

    func jumpToChapter(_ chapter: MediaChapter) {
        guard !isLiveStream, chapter.startSeconds.isFinite else { return }
        let target = max(0, chapter.startSeconds)
        pendingSkipTarget = nil
        skipGeneration += 1
        let generation = skipGeneration
        updateActiveChapter(at: target)
        updateActiveSubtitle(at: target)
        player.seek(to: CMTime(seconds: target, preferredTimescale: 600), toleranceBefore: .zero, toleranceAfter: .zero) { [weak self] _ in
            Task { @MainActor in
                guard let self, self.skipGeneration == generation else { return }
                let nowSeconds = self.player.currentTime().seconds
                self.updateActiveChapter(at: nowSeconds)
                self.updateActiveSubtitle(at: nowSeconds)
            }
        }
    }

    func nextChapter() {
        let raw = player.currentTime().seconds
        let seconds = (raw.isFinite && raw >= 0) ? raw : 0
        guard let target = ChapterMarkerParser.nextChapter(after: seconds, in: chapters) else { return }
        jumpToChapter(target)
    }

    func previousChapter(rewindThreshold: TimeInterval = 3.0) {
        let raw = player.currentTime().seconds
        let seconds = (raw.isFinite && raw >= 0) ? raw : 0
        guard let target = ChapterMarkerParser.previousChapter(before: seconds, in: chapters, rewindThreshold: rewindThreshold) else { return }
        jumpToChapter(target)
    }

    @discardableResult
    func handlePiPEvent(_ event: PiPEvent) -> [PiPEffect] {
        var next = pipState
        let effects = next.transition(event)
        if next != pipState {
            pipState = next
        }
        for effect in effects {
            switch effect {
            case .pauseLocalAudio:
                player.pause()
            case .resumeLocalPlayback:
                if queue.current != nil {
                    player.play()
                    if playbackRate != 1.0 {
                        player.rate = playbackRate
                    }
                }
            case .startSystemPiP, .stopSystemPiP, .restoreForegroundUI:
                break
            }
        }
        return effects
    }

    private func failed() {
        recovery.cancel()
        player.pause()
        // Judged only after a failure, so a wrong device clock cannot block a link that still works.
        let expired = queue.current.map { source in
            SourceFreshnessPolicy()?.evaluate(candidate: source, discoveredAt: Date(), expiresAt: SourceExpiry.declared(in: source.url)).state.isUsable == false
        } ?? false
        let text = expired
            ? "This video's link has expired. Find it on its page again to get a new link."
            : "The source could not play. It may have expired, need the website session, or use an unsupported codec. Find it on its page again or try another source."
        queue.fail(text); message = text
    }

    func retry() { loadCurrent() }
    func skip() {
        queue.finishCurrent()
        queueStore.save(queue)
        loadCurrent()
    }

    func remove(id: String) {
        let removingCurrent = queue.current?.id == id
        queue.remove(id: id)
        queueStore.save(queue)
        if removingCurrent { loadCurrent() }
    }

    func stop() {
        message = nil
        rediscovering = nil
        pendingSkipTarget = nil
        skipGeneration += 1
        audioSessionConfigured = false
        recovery.cancel()
        clearSubtitles()
        clearChapters()
        handlePiPEvent(.stop)
        removeTimeObserver()
        resetQualityAndLiveState()
        if !availableSubtitles.isEmpty { availableSubtitles = [] }
        if selectedSubtitleID != nil { selectedSubtitleID = nil }
        if !subtitleSyncAdjuster.isZero { subtitleSyncAdjuster.reset() }
        if subtitleError != nil { subtitleError = nil }
        if playbackRate != 1.0 { playbackRate = 1.0 }
        player.pause(); player.replaceCurrentItem(with: nil)
        statusObservation = nil; seekableRangesObservation = nil; endTask?.cancel(); failTask?.cancel()
        queue.clear()
        queueStore.clear()
    }

    func closePrivatePlayback() {
        handlePiPEvent(.enterPrivateCover)
        if queue.current?.isPrivate == true { stop() }
        queue.removePrivateItems()
        queueStore.save(queue)
        Task { await HLSManifest.clearCache() }
    }
}
