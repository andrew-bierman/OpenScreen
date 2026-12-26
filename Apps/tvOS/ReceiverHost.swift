import AVFoundation
import Foundation
import Network
import Observation
import CastCore

@MainActor @Observable
final class ReceiverHost {
    typealias IdentityLoader = @Sendable (String) throws -> DeviceIdentity
    typealias TrustRecordsLoader = @Sendable (String) throws -> [TrustedDevice]
    private let legacyPairingForTests: Bool
    private let identityLoader: IdentityLoader
    private let trustRecordsLoader: TrustRecordsLoader
    private(set) var approvalServer: ReceiverApprovalServer?
    private var approvalTrustStore: DeviceTrustStore?
    private(set) var hasMedia = false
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
    private(set) var code = ""
    private(set) var message = "Starting receiver"
    private(set) var isListening = false
    var listeningPort: NWEndpoint.Port? {
        guard isListening, let port = listener?.port, port != .any else { return nil }
        return port
    }
    private var listener: NWListener?
    private var channels: [SecureReceiverChannel] = []
    private var generation = UUID()
    private var attempts = 0
    private var monitor: Task<Void, Never>?
    private var expiry: Task<Void, Never>?
    private var secret: PairingSecret?
    private(set) var sessionAuthority = ReceiverSessionAuthority(maxQueueItems: 100)
    private(set) var activeSubtitleText: String?
    /// The chosen track of the current video. Each load starts on the first one.
    private(set) var selectedSubtitleIndex: Int?
    /// Set when the queue moved on while Multiview hid its player, so the next item loads once the grid closes.
    private var queueLoadDeferred = false
    private var resumeTask: Task<Void, Never>?
    private let recovery = StalledLoadRecovery()
    private var endObserver: NSObjectProtocol?
    private var subtitleCues: [SubtitleCue] = []
    private var subtitleTask: Task<Void, Never>?
    private var timeObserver: Any?
    private static let redactedTitle = "Private source"
    func observeEnd() {
        if let endObserver { NotificationCenter.default.removeObserver(endObserver) }
        endObserver = NotificationCenter.default.addObserver(forName: .AVPlayerItemDidPlayToEndTime, object: nil, queue: .main) { [weak self] notification in
            let item = notification.object as? AVPlayerItem
            Task { @MainActor in
                guard let self, let item else { return }
                self.finishQueueItem(item)
            }
        }
    }
    private func finishQueueItem(_ item: AVPlayerItem) {
        // Loading the next video replaces the player item, so a second end for the old one is ignored here.
        guard !multiview.isActive, item === player.currentItem else { return }
        executeLocal(.next)
    }
    /// Moves on from a video that already ended, when its end could not start another one.
    private func continueIfCurrentEnded() {
        guard let item = player.currentItem, item.status == .readyToPlay,
              item.duration.seconds.isFinite, player.currentTime().seconds >= item.duration.seconds else { return }
        finishQueueItem(item)
    }
    private func exitMultiview() {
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
    private var currentCandidate: MediaCandidate? {
        let items = sessionAuthority.queue.items
        return items.indices.contains(sessionAuthority.playbackIndex) ? items[sessionAuthority.playbackIndex] : nil
    }
    private func loadCurrent() {
        queueLoadDeferred = false
        let items = sessionAuthority.queue.items
        let index = sessionAuthority.playbackIndex
        guard items.indices.contains(index) else {
            clearSubtitles()
            player.replaceCurrentItem(with: nil)
            hasMedia = false
            return
        }
        let candidate = items[index]
        player.isMuted = false
        player.replaceCurrentItem(with: AVPlayerItem(url: DemoMedia.playbackURL(for: candidate.url)))
        hasMedia = true
        player.play()
        loadSubtitles(for: candidate.subtitles.first)
        selectedSubtitleIndex = candidate.subtitles.isEmpty ? nil : 0
        recoverCurrentIfStalled()
    }
    private func recoverCurrentIfStalled() {
        let items = sessionAuthority.queue.items
        let index = sessionAuthority.playbackIndex
        guard items.indices.contains(index) else { return }
        let url = items[index].url
        recovery.watch(player) { [weak self] in
            self?.player.replaceCurrentItem(with: AVPlayerItem(url: DemoMedia.playbackURL(for: url))); self?.player.play()
        }
    }
    private func clearSubtitles() {
        subtitleTask?.cancel()
        subtitleTask = nil
        subtitleCues = []
        activeSubtitleText = nil
        selectedSubtitleIndex = nil
        if let timeObserver {
            player.removeTimeObserver(timeObserver)
            self.timeObserver = nil
        }
    }
    private func loadSubtitles(for track: SubtitleTrack?) {
        clearSubtitles()
        guard let track else { return }
        let interval = CMTime(seconds: 0.25, preferredTimescale: 600)
        timeObserver = player.addPeriodicTimeObserver(forInterval: interval, queue: .main) { [weak self] time in
            Task { @MainActor in
                guard let self else { return }
                self.showSubtitle(at: time.seconds)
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
    private func showSubtitle(at seconds: Double) {
        activeSubtitleText = subtitleCues.first { seconds >= $0.startSeconds && seconds <= $0.endSeconds }?.text
    }
    func start() {
        revoke()
        observeEnd()
        if !legacyPairingForTests { startApproval(); return }
        do {
            let secret = try PairingSecret()
            self.secret = secret; code = secret.code
            let token = generation
            let listener = try NWListener(using: SecureReceiverChannel.parameters(key: secret.bytes))
            listener.service = NWListener.Service(name: "OpenScreen TV", type: ReceiverWire.service)
            listener.newConnectionHandler = { [weak self] connection in
                Task { @MainActor in
                    guard let self, self.generation == token, secret.isValid(at: Date()), self.attempts < 12, self.channels.count < 4 else { connection.cancel(); return }
                    self.attempts += 1
                    let channel = SecureReceiverChannel(connection: connection)
                    self.channels.append(channel)
                    channel.onPacket = { [weak self, weak channel] packet in
                        guard let self, let channel, self.generation == token,
                              self.channels.contains(where: { $0 === channel }), let command = packet.command else { return }
                        self.execute(command); channel.send(ReceiverPacket(status: self.status()))
                    }
                    channel.onState = { [weak self, weak channel] state in
                        if state.hasPrefix("Disconnected"), let channel { self?.channels.removeAll { $0 === channel } }
                    }
                    channel.start()
                }
            }
            listener.stateUpdateHandler = { [weak self] state in
                Task { @MainActor in
                    guard let self, self.generation == token else { return }
                    switch state {
                    case .ready: self.isListening = true; self.message = "Ready to pair"
                    case .failed: self.isListening = false; self.message = "Local network unavailable. Check network settings and retry."
                    case .waiting: self.isListening = false; self.message = "Waiting for local network. Check Wi-Fi and network permissions."
                    case .cancelled: self.isListening = false
                    default: break
                    }
                }
            }
            self.listener = listener; listener.start(queue: .main)
            expiry = Task { [weak self] in
                try? await Task.sleep(for: .seconds(600))
                guard !Task.isCancelled else { return }
                self?.expirePairingCode()
            }
            monitor = Task { [weak self] in
                while !Task.isCancelled {
                    try? await Task.sleep(for: .seconds(1))
                    guard !Task.isCancelled, let self else { return }
                    let packet = ReceiverPacket(status: self.status())
                    self.channels.forEach { $0.send(packet) }
                }
            }
        } catch { message = "Receiver could not start. Retry on your local network." }
    }
    /// Identity generation signs a certificate and touches the Keychain, so it must not run on the
    /// main actor at launch; the listener starts once the identity and persisted trust are ready.
    private func startApproval() {
        let token = generation
        let identityLoader = identityLoader
        let trustRecordsLoader = trustRecordsLoader
        message = "Starting receiver"
        Task { [weak self] in
            do {
                let loaded = try await Task.detached(priority: .userInitiated) {
                    let identity = try identityLoader("org.openscreen.tv.identity.v2")
                    let records = try trustRecordsLoader("org.openscreen.tv.trust.v2")
                    return (identity, records)
                }.value
                guard let self, self.generation == token else { return }
                let trust = try DeviceTrustStore(namespace: "org.openscreen.tv.trust.v2", preloadedRecords: loaded.1)
                self.installApprovalServer(identity: loaded.0, trust: trust)
            } catch {
                guard let self, self.generation == token else { return }
                self.message = "Could not prepare secure pairing. Try again."
            }
        }
    }

    private func installApprovalServer(identity: DeviceIdentity, trust: DeviceTrustStore) {
        approvalTrustStore = trust
        let server = ReceiverApprovalServer(identity: identity, trustStore: trust, displayName: "OpenScreen TV")
        // No `onCommand` fallback: every authorized command carries its TLS-derived controller
        // identity through `onSessionCommand`, so nothing can act as the owner anonymously.
        server.onSessionCommand = { [weak self] command, controllerID, metadata in
            guard let self else { return nil }
            let response = self.executeSessionCommand(command, controllerID: controllerID, metadata: metadata)
            return (self.status(viewer: controllerID), response.map(SessionResponseWire.init(from:)))
        }
        server.onControllerDisconnected = { [weak self] controllerID in
            self?.controllerDisconnected(controllerID)
        }
        server.statusProvider = { [weak self] in self?.status(viewer: nil) }
        server.viewerStatusProvider = { [weak self] controllerID in self?.status(viewer: controllerID) }
        approvalServer = server
        #if DEBUG
        // UI automation uses an explicit port to isolate approval and playback from
        // discovery while preserving the same TLS identity and local approval gate.
        let arguments = ProcessInfo.processInfo.arguments
        if let index = arguments.firstIndex(of: "--ui-test-port"),
           arguments.indices.contains(index + 1),
           let number = UInt16(arguments[index + 1]), number > 0,
           let port = NWEndpoint.Port(rawValue: number) {
            server.start(port: port)
        } else { server.start() }
        #else
        server.start()
        #endif
        monitor = Task { [weak self] in
            while !Task.isCancelled {
                try? await Task.sleep(for: .seconds(1))
                guard !Task.isCancelled, let self else { return }
                self.approvalServer?.broadcastStatus()
            }
        }
    }
    func retryDiscovery() {
        if let approvalServer { approvalServer.stop(); approvalServer.start() }
        else { start() }
    }
    func forgetPhone(_ fingerprint: String) { approvalServer?.forget(fingerprint: fingerprint) }
    func forgetAllPhones() { approvalServer?.forgetAll() }
    func expirePairingCode() {
        isListening = false; listener?.cancel(); listener = nil; secret = nil; code = ""
        message = "Pairing code expired. Existing playback continues; generate a new code to pair again."
    }
    func revoke() {
        // Revocation does its own cleanup below, so stopping must not start the next item first.
        approvalServer?.onControllerDisconnected = nil
        approvalServer?.stop(); approvalServer = nil
        generation = UUID(); isListening = false; listener?.cancel(); listener = nil
        channels.forEach { $0.cancel() }; channels.removeAll()
        monitor?.cancel(); expiry?.cancel(); attempts = 0; secret = nil; code = ""
        multiview.exit(preservingQueuePlayer: false)
        recovery.cancel()
        clearSubtitles()
        sessionAuthority.markDisconnected()
        sessionAuthority.releaseOwnership()
        // The public queue survives a revoke for an explicit retry.
        sessionAuthority.removePrivateItems()
        queueLoadDeferred = false
        player.isMuted = false
        player.pause(); player.replaceCurrentItem(with: nil); hasMedia = false
        message = "Pairing revoked"
    }

    func controllerDisconnected(_ controllerID: ControllerID) {
        // Capture the owner before release: only the owner's departure may remove private content.
        let owner = sessionAuthority.activeControllerID
        sessionAuthority.releaseOwnership(ifHeldBy: controllerID)
        if PrivateSessionCleanupPolicy.shouldCleanUpOnDisconnect(disconnecting: controllerID, owner: owner) {
            removePrivateItemsAndStopIfNeeded()
        }
    }

    private func removePrivateItemsAndStopIfNeeded() {
        let leaveMultiview = multiview.removePrivateTiles()
        let items = sessionAuthority.queue.items
        let index = sessionAuthority.playbackIndex
        let currentWasPrivate = items.indices.contains(index) && items[index].isPrivate
        sessionAuthority.removePrivateItems()
        if currentWasPrivate {
            clearSubtitles()
            player.pause()
            player.replaceCurrentItem(with: nil)
            hasMedia = false
            if !sessionAuthority.queue.items.isEmpty {
                // The grid does not show the queue player, so starting it now would play unseen audio.
                if multiview.isActive { queueLoadDeferred = true } else { loadCurrent() }
            }
        }
        if leaveMultiview { exitMultiview() }
    }

    /// Commands from the legacy pairing path and tests. Production remote commands arrive via
    /// `executeSessionCommand` with an authenticated controller, so this must never act as the owner there.
    func execute(_ command: ReceiverCommand) {
        guard legacyPairingForTests else { return }
        executeLocal(command)
    }

    /// Commands that originate on the TV itself: auto-advance at the end of an item and the on-screen
    /// Multiview exit. They run with the current owner's authority, or without claiming ownership.
    func executeLocal(_ command: ReceiverCommand) {
        if let owner = sessionAuthority.activeControllerID {
            _ = executeSessionCommand(command, controllerID: owner, metadata: nil)
        } else {
            // The legacy pairing path has no TLS peer. Apply the command without
            // installing a synthetic controller that would block a real phone.
            _ = executeSessionCommand(
                command,
                controllerID: ControllerID("local-receiver"),
                metadata: nil,
                claimController: false
            )
        }
    }

    /// True while the single player shows a bundled sample, which has its own on-screen controls because
    /// no phone may be connected.
    var isPlayingDemo: Bool {
        let items = sessionAuthority.queue.items
        let index = sessionAuthority.playbackIndex
        return hasMedia && !multiview.isActive && items.indices.contains(index) && DemoMedia.clip(for: items[index].url) != nil
    }

    func playDemo() {
        let clip = DemoMedia.Clip.aurora
        executeLocal(.load(clip.url, title: clip.title))
    }

    func playMultiviewDemo() {
        for clip in DemoMedia.Clip.allCases { executeLocal(.addView(clip.url, title: clip.title)) }
    }

    @discardableResult
    func executeSessionCommand(
        _ command: ReceiverCommand,
        controllerID: ControllerID,
        metadata: SessionCommandMetadata?,
        claimController: Bool = true
    ) -> SessionResponse? {
        guard command.isValid else {
            return SessionResponse(
                snapshot: sessionAuthority.snapshot(),
                acknowledgedOperationID: metadata?.operationID,
                outcome: .rejected(.invalidCommand)
            )
        }
        let targetSession = metadata?.sessionID ?? sessionAuthority.sessionID
        let operationID = metadata?.operationID ?? OperationID()
        let isTakeover = metadata?.takeover == true
        if isTakeover {
            let previousOwner = sessionAuthority.activeControllerID
            let takeoverResponse = sessionAuthority.takeover(
                by: controllerID,
                sessionID: targetSession,
                operationID: OperationID("takeover:\(operationID.rawValue)")
            )
            if case .applied = takeoverResponse.outcome {
                if PrivateSessionCleanupPolicy.shouldCleanUpOnTakeover(previousOwner: previousOwner, newOwner: controllerID) {
                    removePrivateItemsAndStopIfNeeded()
                }
            } else {
                return takeoverResponse
            }
        }
        let indexBefore = sessionAuthority.playbackIndex
        let itemBefore = sessionAuthority.currentItemID
        let envelope = SessionCommandEnvelope(
            sessionID: targetSession,
            expectedRevision: isTakeover ? nil : metadata?.expectedRevision,
            operationID: operationID,
            controllerID: controllerID,
            command: command
        )
        if multiview.isActive {
            switch command {
            case .next, .retryCurrent, .removeCurrent, .seek, .playItem, .removeItem, .selectSubtitle:
                // Queue navigation waits for Multiview to exit. Ownership and revision are still
                // enforced, and the controller gets an explicit acknowledgement or rejection.
                return sessionAuthority.acknowledgeWithoutApplying(envelope)
            default: break
            }
        }
        let response = sessionAuthority.apply(envelope, claimController: claimController)
        guard case .applied = response.outcome else {
            return response
        }
        switch command {
        case .load:
            multiview.exit(preservingQueuePlayer: false)
            player.isMuted = false
            loadCurrent()
        case .enqueue:
            if player.currentItem == nil && !multiview.isActive, !sessionAuthority.queue.items.isEmpty {
                sessionAuthority.selectPlaybackIndex(sessionAuthority.queue.items.count - 1)
                loadCurrent()
            } else { continueIfCurrentEnded() }
        case .addView(let url, let title, let isPrivate):
            let primary: MultiviewTile?
            let playingIndex = sessionAuthority.playbackIndex
            if let id = sessionAuthority.currentItemID, player.currentItem != nil {
                let entry = sessionAuthority.queue.items[playingIndex]
                primary = MultiviewTile(id: id, url: entry.url, title: entry.title, player: player, usesQueuePlayer: true, isPrivate: entry.isPrivate)
            } else { primary = nil }
            multiview.add(url: url, title: title, isPrivate: isPrivate, primary: primary)
        case .removeView(let id):
            multiview.remove(id)
            if !multiview.isActive && queueLoadDeferred { loadCurrent() }
        case .focusAudio(let id): multiview.focusAudio(id)
        case .expandView(let id): multiview.expand(id)
        case .restoreGrid: multiview.restoreGrid()
        case .retryView(let id): multiview.retry(id)
        case .exitMultiview: if multiview.isActive { exitMultiview() } // A repeated exit must not forget a pause.
        case .next, .playItem:
            if sessionAuthority.playbackIndex != indexBefore { loadCurrent() }
        case .removeItem:
            // Removing an earlier item moves the index, but the same video keeps playing.
            if sessionAuthority.currentItemID != itemBefore { loadCurrent() }
        case .selectSubtitle(let index, let itemID):
            guard itemID == sessionAuthority.currentItemID, let candidate = currentCandidate else { break }
            loadSubtitles(for: index.map { candidate.subtitles[$0] })
            selectedSubtitleIndex = index
        case .retryCurrent: loadCurrent()
        case .removeCurrent:
            loadCurrent()
        case .play: if multiview.isActive { multiview.play() } else { player.play() }
        case .pause:
            resumeTask?.cancel()
            if multiview.isActive { multiview.pause() } else { player.pause() }
        case .stop:
            queueLoadDeferred = false
            recovery.cancel()
            multiview.exit(preservingQueuePlayer: false)
            clearSubtitles()
            player.isMuted = false
            player.pause()
            player.replaceCurrentItem(with: nil)
        case .seek(let position):
            guard let duration = player.currentItem?.duration.seconds, duration.isFinite, position <= duration else { break }
            player.seek(to: CMTime(seconds: position, preferredTimescale: 600))
        case .status: break
        }
        hasMedia = player.currentItem != nil
        // An addition can also start the next video. Report that revision, so the phone's next command is not stale.
        guard sessionAuthority.revision != response.snapshot.revision else { return response }
        return SessionResponse(
            snapshot: sessionAuthority.snapshot(),
            acknowledgedOperationID: response.acknowledgedOperationID,
            outcome: response.outcome
        )
    }
    /// Status as seen by `viewer`. Private titles are shown only to the session owner; a nil viewer is
    /// the local receiver UI.
    func status(viewer: ControllerID? = nil) -> ReceiverStatus {
        let redact = viewer != nil && viewer != sessionAuthority.activeControllerID
        var result = ReceiverPlaybackStatus.observe(player)
        result.multiviewLimit = MultiviewPlayback.limit
        if multiview.isActive {
            result.phase = "Multiview"
            result.message = nil
            result.duration = nil
            let privateTiles = redact ? multiview.privateTileIDs : []
            result.tiles = multiview.statuses().map { tile in
                privateTiles.contains(tile.id)
                    ? ReceiverTileStatus(id: tile.id, title: Self.redactedTitle, phase: tile.phase, message: tile.message, hasAudio: tile.hasAudio)
                    : tile
            }
            result.expandedTileID = multiview.expandedTileID
        }
        if let notice = multiview.notice { result.message = notice }
        let items = sessionAuthority.queue.items
        result.queueCount = items.count
        if items.indices.contains(sessionAuthority.playbackIndex) {
            let current = items[sessionAuthority.playbackIndex]
            result.currentTitle = redact && current.isPrivate ? Self.redactedTitle : current.title
            result.currentID = sessionAuthority.currentItemID
            if !current.subtitles.isEmpty, !(redact && current.isPrivate) {
                result.subtitles = current.subtitles.map { ReceiverSubtitleLabel(label: $0.label, language: $0.language) }
                result.selectedSubtitle = selectedSubtitleIndex
            }
        }
        let range = ReceiverQueueWindow.range(count: items.count, current: sessionAuthority.playbackIndex)
        result.queue = ReceiverQueueWindow(firstIndex: range.lowerBound, items: range.compactMap { index in
            sessionAuthority.itemID(at: index).map {
                ReceiverQueueEntry(id: $0, title: redact && items[index].isPrivate
                    ? Self.redactedTitle : ReceiverStatus.shortened(items[index].title))
            }
        })
        return result
    }
}
