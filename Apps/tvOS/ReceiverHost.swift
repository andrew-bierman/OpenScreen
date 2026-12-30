import AVFoundation
import Foundation
import Network
import Observation
import CastCore

@MainActor @Observable
final class ReceiverHost {
    typealias IdentityLoader = @Sendable (String) throws -> DeviceIdentity
    typealias TrustRecordsLoader = @Sendable (String) throws -> [TrustedDevice]
    let legacyPairingForTests: Bool
    let identityLoader: IdentityLoader
    let trustRecordsLoader: TrustRecordsLoader
    var approvalServer: ReceiverApprovalServer?
    var approvalTrustStore: DeviceTrustStore?
    var hasMedia = false
    var pairedDevices: [TrustedDevice] { approvalTrustStore?.records ?? [] }
    var connectionMessage: String { approvalServer?.message ?? message }

    init(legacyPairingForTests: Bool = false,
         identityLoader: @escaping IdentityLoader = { try DeviceIdentity.load(namespace: $0) },
         trustRecordsLoader: @escaping TrustRecordsLoader = { try DeviceTrustStore.loadRecords(namespace: $0, inMemory: false) }) {
        self.legacyPairingForTests = legacyPairingForTests
        self.identityLoader = identityLoader
        self.trustRecordsLoader = trustRecordsLoader
    }

    let player = AVPlayer()
    let multiview = MultiviewPlayback()
    var code = ""
    var message = "Starting receiver"
    var isListening = false
    var listeningPort: NWEndpoint.Port? {
        guard isListening, let port = listener?.port, port != .any else { return nil }
        return port
    }
    var listener: NWListener?
    var channels: [SecureReceiverChannel] = []
    var generation = UUID()
    var attempts = 0
    var monitor: Task<Void, Never>?
    var expiry: Task<Void, Never>?
    var secret: PairingSecret?
    var sessionAuthority = ReceiverSessionAuthority(maxQueueItems: 100)
    private(set) var activeSubtitleText: String?
    /// The chosen track of the current video. Each load starts on the first one.
    private(set) var selectedSubtitleIndex: Int?
    /// Set when the queue moved on while Multiview hid its player, so the next item loads once the grid closes.
    var queueLoadDeferred = false
    var resumeTask: Task<Void, Never>?
    let recovery = StalledLoadRecovery()
    private var endObserver: NSObjectProtocol?
    private var subtitleCues: [SubtitleCue] = []
    private var subtitleTask: Task<Void, Never>?
    private var timeObserver: Any?
    private static let redactedTitle = "Private source"

    func observeEnd() {
        if let endObserver { NotificationCenter.default.removeObserver(endObserver) }
        endObserver = NotificationCenter.default.addObserver(forName: .AVPlayerItemDidPlayToEndTime, object: nil, queue: .main) { [weak self] notification in
            guard let item = notification.object as? AVPlayerItem else { return }
            MainActor.assumeIsolated {
                self?.finishQueueItem(item)
            }
        }
    }

    private func finishQueueItem(_ item: AVPlayerItem) {
        // Loading the next video replaces the player item, so a second end for the old one is ignored here.
        guard !multiview.isActive, item === player.currentItem else { return }
        executeLocal(.next)
    }

    /// Moves on from a video that already ended, when its end could not start another one.
    func continueIfCurrentEnded() {
        guard let item = player.currentItem, item.status == .readyToPlay,
              item.duration.seconds.isFinite, player.currentTime().seconds >= item.duration.seconds else { return }
        finishQueueItem(item)
    }

    func exitMultiview() {
        let wasPaused = multiview.isUserPaused
        multiview.exit(preservingQueuePlayer: true)
        defer { if !wasPaused { keepPlayingAfterGridCloses() } }
        if queueLoadDeferred { loadCurrent(); return }
        // Retrying the queue's tile hands its recovery to the tile, which is now gone.
        if player.currentItem?.status == .unknown { recoverCurrentIfStalled() }
        continueIfCurrentEnded()
    }

    /// The video moves to another view when the grid closes, and tvOS can pause it then or shortly after.
    private func keepPlayingAfterGridCloses() {
        resumeTask?.cancel()
        guard let item = player.currentItem else { return }
        let checks = multiview.resumeChecks
        resumeTask = Task { [weak self] in
            for delay in checks {
                try? await Task.sleep(for: delay)
                guard let self, self.isStillPlayingAlone(item) else { return }
                guard MultiviewPlayback.resumeIfPaused(self.player) else { continue }
                // The Siri Remote pauses the player directly, which looks the same as a pause by tvOS.
                // Once the restart has worked, any later pause is taken as the viewer's own.
                repeat {
                    try? await Task.sleep(for: .milliseconds(500))
                    guard self.isStillPlayingAlone(item) else { return }
                } while self.player.timeControlStatus == .waitingToPlayAtSpecifiedRate
                if self.player.timeControlStatus == .playing { return }
            }
        }
    }

    /// False once the resume above was cancelled, or something else took over the player.
    private func isStillPlayingAlone(_ item: AVPlayerItem) -> Bool {
        !Task.isCancelled && !multiview.isActive && player.currentItem === item
    }

    var currentCandidate: MediaCandidate? {
        let items = sessionAuthority.queue.items
        return items.indices.contains(sessionAuthority.playbackIndex) ? items[sessionAuthority.playbackIndex] : nil
    }

    func setHasMedia(_ value: Bool) {
        if hasMedia != value { hasMedia = value }
    }

    func loadCurrent() {
        queueLoadDeferred = false
        guard let candidate = currentCandidate else {
            clearSubtitles()
            player.replaceCurrentItem(with: nil)
            setHasMedia(false)
            return
        }
        player.isMuted = false
        player.replaceCurrentItem(with: AVPlayerItem(url: DemoMedia.playbackURL(for: candidate.url)))
        setHasMedia(true)
        player.play()
        loadSubtitles(at: candidate.subtitles.isEmpty ? nil : 0, of: candidate)
        recoverCurrentIfStalled()
    }

    private func recoverCurrentIfStalled() {
        guard let url = currentCandidate?.url else { return }
        recovery.watch(player) { [weak self] in
            self?.player.replaceCurrentItem(with: AVPlayerItem(url: DemoMedia.playbackURL(for: url))); self?.player.play()
        }
    }

    func clearSubtitles() {
        subtitleTask?.cancel()
        subtitleTask = nil
        subtitleCues = []
        if activeSubtitleText != nil { activeSubtitleText = nil }
        if selectedSubtitleIndex != nil { selectedSubtitleIndex = nil }
        if let timeObserver {
            player.removeTimeObserver(timeObserver)
            self.timeObserver = nil
        }
    }

    func loadSubtitles(at index: Int?, of candidate: MediaCandidate) {
        clearSubtitles()
        guard let index else { return }
        selectedSubtitleIndex = index
        let track = candidate.subtitles[index]
        let interval = CMTime(seconds: 0.25, preferredTimescale: 600)
        timeObserver = player.addPeriodicTimeObserver(forInterval: interval, queue: .main) { [weak self] time in
            let seconds = time.seconds
            MainActor.assumeIsolated {
                self?.showSubtitle(at: seconds)
            }
        }
        subtitleTask = Task { [weak self] in
            guard let text = try? await SubtitleSource.text(from: track.url),
                  let cues = try? SubtitleConverter.cues(from: text, format: track.format),
                  !Task.isCancelled
            else { return }
            guard let self else { return }
            self.subtitleCues = cues
            // A paused player reports no time, so a newly chosen track would stay hidden.
            self.showSubtitle(at: self.player.currentTime().seconds)
        }
    }

    func showSubtitle(at seconds: Double) {
        guard !subtitleCues.isEmpty else {
            if activeSubtitleText != nil { activeSubtitleText = nil }
            return
        }
        let next = SubtitleConverter.activeCueText(at: seconds, in: subtitleCues)
        if activeSubtitleText != next {
            activeSubtitleText = next
        }
    }

    /// Status as seen by `viewer`. Private titles are shown only to the session owner; a nil viewer is
    /// the local receiver UI.
    func status(viewer: ControllerID? = nil) -> ReceiverStatus {
        let redact = viewer != nil && viewer != sessionAuthority.activeControllerID
        var result = ReceiverPlaybackStatus.observe(player)
        result.multiviewLimit = MultiviewPlayback.limit
        if multiview.isActive {
            result.phase = ReceiverPhase.multiview.rawValue
            result.message = nil
            result.duration = nil
            let tiles = multiview.statuses()
            if redact {
                let privateTiles = multiview.privateTileIDs
                result.tiles = privateTiles.isEmpty ? tiles : tiles.map { tile in
                    privateTiles.contains(tile.id)
                        ? ReceiverTileStatus(id: tile.id, title: Self.redactedTitle, phase: tile.phase, message: tile.message, hasAudio: tile.hasAudio)
                        : tile
                }
            } else {
                result.tiles = tiles
            }
            result.expandedTileID = multiview.expandedTileID
        }
        if let notice = multiview.notice { result.message = notice }
        let items = sessionAuthority.queue.items
        result.queueCount = items.count
        if let current = currentCandidate {
            result.currentTitle = redact && current.isPrivate ? Self.redactedTitle : current.title
            result.currentID = sessionAuthority.currentItemID
            if !current.subtitles.isEmpty, !(redact && current.isPrivate) {
                result.subtitles = current.subtitles.map { ReceiverSubtitleLabel(label: $0.label, language: $0.language) }
                result.selectedSubtitle = selectedSubtitleIndex
            }
        }
        let range = ReceiverQueueWindow.range(count: items.count, current: sessionAuthority.playbackIndex)
        var queueEntries: [ReceiverQueueEntry] = []
        queueEntries.reserveCapacity(range.count)
        for index in range {
            guard let id = sessionAuthority.itemID(at: index) else { continue }
            let item = items[index]
            queueEntries.append(ReceiverQueueEntry(
                id: id,
                title: redact && item.isPrivate ? Self.redactedTitle : ReceiverStatus.shortened(item.title)
            ))
        }
        result.queue = ReceiverQueueWindow(firstIndex: range.lowerBound, items: queueEntries)
        return result
    }
}
