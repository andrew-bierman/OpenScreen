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
    @ObservationIgnored private var statusObservation: NSKeyValueObservation?
    @ObservationIgnored private var routeObservation: NSKeyValueObservation?
    @ObservationIgnored private var endTask: Task<Void, Never>?
    @ObservationIgnored private var failTask: Task<Void, Never>?
    @ObservationIgnored private let recovery = StalledLoadRecovery()
    @ObservationIgnored private var subtitleCues: [SubtitleCue] = []
    @ObservationIgnored private var subtitleTask: Task<Void, Never>?
    @ObservationIgnored private var timeObserver: Any?
    private static let ephemeralSession = URLSession(configuration: .ephemeral)
    var destination: String { player.isExternalPlaybackActive ? "AirPlay" : "This iPhone or iPad" }

    init() {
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
        queue.clear(); queue.enqueue(source); loadCurrent()
    }
    func loadCurrent() {
        guard let source = queue.current else { stop(); return }
        message = nil
        queue.setPhase(.loading)
        do {
            try AVAudioSession.sharedInstance().setCategory(.playback, mode: .moviePlayback)
            try AVAudioSession.sharedInstance().setActive(true)
        } catch { message = "Audio playback could not start. Try again." }
        start(source.url)
        availableSubtitles = source.subtitles
        selectSubtitle(source.subtitles.first?.id)
        recovery.watch(player) { [weak self] in self?.start(source.url) }
    }
    private func start(_ url: URL) {
        let item = AVPlayerItem(url: url)
        statusObservation = item.observe(\.status, options: [.new, .initial]) { [weak self] item, _ in
            let state = item.status
            Task { @MainActor in
                guard let self, self.player.currentItem === item else { return }
                if state == .failed { self.failed() }
                if state == .readyToPlay { self.queue.setPhase(.playing) }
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
        player.replaceCurrentItem(with: item); player.play()
    }
    func selectSubtitle(_ id: String?) {
        selectedSubtitleID = id
        clearSubtitles()
        guard let id, let track = availableSubtitles.first(where: { $0.id == id }) else { return }
        let interval = CMTime(seconds: 0.25, preferredTimescale: 600)
        timeObserver = player.addPeriodicTimeObserver(forInterval: interval, queue: .main) { [weak self] time in
            Task { @MainActor in
                guard let self else { return }
                let seconds = time.seconds
                self.activeSubtitleText = self.subtitleCues.first { seconds >= $0.startSeconds && seconds <= $0.endSeconds }?.text
            }
        }
        subtitleTask = Task { [weak self] in
            guard let (data, response) = try? await Self.ephemeralSession.data(from: track.url),
                  let http = response as? HTTPURLResponse, (200..<300).contains(http.statusCode),
                  let text = String(data: data, encoding: .utf8),
                  let cues = try? SubtitleConverter.cues(from: text, format: track.format),
                  !Task.isCancelled
            else { return }
            self?.subtitleCues = cues
        }
    }
    private func clearSubtitles() {
        subtitleTask?.cancel()
        subtitleTask = nil
        subtitleCues = []
        activeSubtitleText = nil
        if let timeObserver {
            player.removeTimeObserver(timeObserver)
            self.timeObserver = nil
        }
    }
    private func failed() {
        player.pause()
        let text = "The source could not play. It may have expired, need the website session, or use an unsupported codec. Rediscover it on the page or try another source."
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
        recovery.cancel()
        clearSubtitles()
        availableSubtitles = []
        selectedSubtitleID = nil
        player.pause(); player.replaceCurrentItem(with: nil)
        statusObservation = nil; endTask?.cancel(); failTask?.cancel()
        queue.clear()
    }
    func closePrivatePlayback() { if queue.current?.isPrivate == true { stop() }; queue.removePrivateItems() }
}
