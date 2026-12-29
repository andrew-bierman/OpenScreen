import AVFoundation
import CastCore
import Observation

@MainActor @Observable
final class PlaybackController {
    let player = AVPlayer()
    private(set) var queue = PlaybackQueue()
    private(set) var message: String?
    private(set) var availableSubtitles: [SubtitleTrack] = []
    private(set) var selectedSubtitleID: String?
    private(set) var activeSubtitleText: String?
    private(set) var subtitleError: String?
    private(set) var orderedVariants: [HLSVariant] = []
    private(set) var qualityPreference: HLSQualityPreference = .auto
    private(set) var liveSeekWindow: LiveSeekWindow?
    private(set) var isLiveStream: Bool = false
    private(set) var isAtLiveEdge: Bool = true
    private(set) var playbackRate: Float = 1.0
    static let supportedPlaybackRates: [Float] = [0.5, 1.0, 1.25, 1.5, 2.0]
    @ObservationIgnored private var statusObservation: NSKeyValueObservation?
    @ObservationIgnored private var seekableRangesObservation: NSKeyValueObservation?
    @ObservationIgnored private var routeObservation: NSKeyValueObservation?
    @ObservationIgnored private var endTask: Task<Void, Never>?
    @ObservationIgnored private var failTask: Task<Void, Never>?
    @ObservationIgnored private var manifestTask: Task<Void, Never>?
    @ObservationIgnored private let recovery = StalledLoadRecovery()
    @ObservationIgnored private let stallAfter: Duration
    @ObservationIgnored private var subtitleCues: [SubtitleCue] = []
    @ObservationIgnored private var subtitleTask: Task<Void, Never>?
    @ObservationIgnored private var timeObserver: Any?
    @ObservationIgnored private var pendingResumeTime: CMTime?
    /// The failed item the person went back to its page to find again.
    @ObservationIgnored private var rediscovering: MediaCandidate?
    var destination: String { player.isExternalPlaybackActive ? "AirPlay" : "This iPhone or iPad" }

    init(stallAfter: Duration = .seconds(10)) {
        self.stallAfter = stallAfter
        player.allowsExternalPlayback = true
        routeObservation = player.observe(\.isExternalPlaybackActive) { [weak self] _, _ in
            Task { @MainActor in self?.message = nil }
        }
    }

    func enqueue(_ source: MediaCandidate) { queue.enqueue(source) }
    func play(_ source: MediaCandidate) {
        guard ReceiverCapabilities.appleTV.supports(source.kind) || source.kind == .unknown else {
            message = "This format is not supported by the Apple player. Keep using the website player."; return
        }
        if let failed = rediscovering, failed == queue.current, failed.pageURL == source.pageURL, failed.isPrivate == source.isPrivate {
            queue.replaceCurrent(with: source)
        } else {
            queue.clear(); queue.enqueue(source)
        }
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
        resetQualityAndLiveState()
        queue.setPhase(.loading)
        do {
            try AVAudioSession.sharedInstance().setCategory(.playback, mode: .moviePlayback)
            try AVAudioSession.sharedInstance().setActive(true)
        } catch { message = "Audio playback could not start. Try again." }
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
    private func start(_ url: URL, resumeAt: CMTime? = nil, shouldPlay: Bool = true) {
        let item = AVPlayerItem(url: DemoMedia.playbackURL(for: url))
        pendingResumeTime = resumeAt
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
                self.queue.finishCurrent(); self.loadCurrent()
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
        playbackRate = clamped
        if player.timeControlStatus == .playing {
            player.rate = clamped
        }
    }
    func skip(by delta: Double) {
        guard !isLiveStream, let item = player.currentItem else { return }
        let current = player.currentTime().seconds
        let base = current.isFinite ? current : 0
        let rawDuration = item.duration.seconds
        let duration: Double? = (rawDuration.isFinite && rawDuration > 0) ? rawDuration : nil
        let target = SeekBounds.clamped(base + delta, duration: duration)
        player.seek(to: CMTime(seconds: target, preferredTimescale: 600), toleranceBefore: .zero, toleranceAfter: .zero) { [weak self] _ in
            Task { @MainActor in
                guard let self else { return }
                self.updateActiveSubtitle(at: self.player.currentTime().seconds)
            }
        }
    }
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
    private func reloadAfterStall(_ url: URL) {
        let currentTime = pendingResumeTime ?? player.currentTime()
        let resumeAt: CMTime? = (!isLiveStream && currentTime.isValid && currentTime.isNumeric && currentTime.seconds > 0) ? currentTime : nil
        start(url, resumeAt: resumeAt, shouldPlay: player.timeControlStatus != .paused)
    }
    private func activePlaybackURL(for source: MediaCandidate) -> URL {
        switch qualityPreference {
        case .auto:
            return source.url
        default:
            return PlaybackQualityPolicy.selectVariant(from: orderedVariants, preference: qualityPreference)?.variant.url ?? source.url
        }
    }
    private func loadHLSVariants(for source: MediaCandidate) {
        manifestTask?.cancel()
        guard SafeURL.isNetworkMedia(source.url) else { return }
        let sourceID = source.id
        let sourceURL = source.url
        manifestTask = Task { [weak self] in
            let variants = await HLSManifest.fetchVariants(from: sourceURL)
            let ordered = PlaybackQualityPolicy.orderedVariants(variants)
            guard !Task.isCancelled, let self, self.queue.current?.id == sourceID else { return }
            self.orderedVariants = ordered
        }
    }
    private func resetQualityAndLiveState() {
        manifestTask?.cancel()
        manifestTask = nil
        orderedVariants = []
        qualityPreference = .auto
        liveSeekWindow = nil
        isLiveStream = false
        isAtLiveEdge = true
        pendingResumeTime = nil
    }
    private func updateLiveState() {
        guard let item = player.currentItem else {
            isLiveStream = false
            liveSeekWindow = nil
            isAtLiveEdge = true
            return
        }
        guard item.status == .readyToPlay else { return }
        guard item.duration.isIndefinite else {
            isLiveStream = false
            liveSeekWindow = nil
            isAtLiveEdge = true
            return
        }
        isLiveStream = true
        if let range = item.seekableTimeRanges.last?.timeRangeValue {
            let start = range.start.seconds
            let duration = range.duration.seconds
            if start.isFinite, duration.isFinite {
                let tolerance = duration > 0 ? min(15, max(2, duration * 0.25)) : 0
                if let window = LiveSeekWindow(start: max(0, start), end: max(0, start) + max(0, duration), liveEdgeTolerance: tolerance) {
                liveSeekWindow = window
                let currentSeconds = player.currentTime().seconds
                isAtLiveEdge = currentSeconds.isFinite ? window.isAtLiveEdge(currentSeconds) : true
                return
                }
            }
        }
        liveSeekWindow = nil
        isAtLiveEdge = true
    }
    private func ensureTimeObserver() {
        guard timeObserver == nil else { return }
        let interval = CMTime(seconds: 0.25, preferredTimescale: 600)
        timeObserver = player.addPeriodicTimeObserver(forInterval: interval, queue: .main) { [weak self] time in
            Task { @MainActor in
                guard let self else { return }
                let seconds = time.seconds
                self.updateActiveSubtitle(at: seconds)
                if self.player.currentItem?.duration.isIndefinite == true {
                    self.updateLiveState()
                }
            }
        }
    }
    private func updateActiveSubtitle(at seconds: Double) {
        guard !subtitleCues.isEmpty, seconds.isFinite else {
            activeSubtitleText = nil
            return
        }
        activeSubtitleText = subtitleCues.first { seconds >= $0.startSeconds && seconds <= $0.endSeconds }?.text
    }
    func selectSubtitle(_ id: String?) {
        selectedSubtitleID = id
        subtitleError = nil
        clearSubtitles()
        guard let id, let track = availableSubtitles.first(where: { $0.id == id }) else { return }
        ensureTimeObserver()
        subtitleTask = Task { [weak self] in
            do {
                let text = try await SubtitleSource.text(from: track.url)
                let cues = try SubtitleConverter.cues(from: text, format: track.format)
                guard !Task.isCancelled, let self, self.selectedSubtitleID == id else { return }
                self.subtitleCues = cues
                self.updateActiveSubtitle(at: self.player.currentTime().seconds)
            } catch {
                guard !Task.isCancelled, let self, self.selectedSubtitleID == id else { return }
                self.selectedSubtitleID = nil
                self.subtitleError = "Subtitles could not be loaded for this track."
            }
        }
    }
    private func clearSubtitles() {
        subtitleTask?.cancel()
        subtitleTask = nil
        subtitleCues = []
        activeSubtitleText = nil
    }
    private func removeTimeObserver() {
        if let timeObserver {
            player.removeTimeObserver(timeObserver)
            self.timeObserver = nil
        }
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
    func skip() { queue.finishCurrent(); loadCurrent() }
    func remove(id: String) {
        let removingCurrent = queue.current?.id == id
        queue.remove(id: id)
        if removingCurrent { loadCurrent() }
    }
    func stop() {
        message = nil
        rediscovering = nil
        recovery.cancel()
        clearSubtitles()
        removeTimeObserver()
        resetQualityAndLiveState()
        availableSubtitles = []
        selectedSubtitleID = nil
        subtitleError = nil
        playbackRate = 1.0
        player.pause(); player.replaceCurrentItem(with: nil)
        statusObservation = nil; seekableRangesObservation = nil; endTask?.cancel(); failTask?.cancel()
        queue.clear()
    }
    func closePrivatePlayback() { if queue.current?.isPrivate == true { stop() }; queue.removePrivateItems() }
}
