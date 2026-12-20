import AVFoundation
import CastCore
import Observation

@MainActor @Observable
final class PlaybackController {
    let player = AVPlayer()
    private(set) var queue = PlaybackQueue()
    private(set) var message: String?
    @ObservationIgnored private var statusObservation: NSKeyValueObservation?
    @ObservationIgnored private var routeObservation: NSKeyValueObservation?
    @ObservationIgnored private var endTask: Task<Void, Never>?
    @ObservationIgnored private var failTask: Task<Void, Never>?
    @ObservationIgnored private let recovery = StalledLoadRecovery()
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
        player.pause(); player.replaceCurrentItem(with: nil)
        statusObservation = nil; endTask?.cancel(); failTask?.cancel()
        queue.clear()
    }
    func closePrivatePlayback() { if queue.current?.isPrivate == true { stop() }; queue.removePrivateItems() }
}
