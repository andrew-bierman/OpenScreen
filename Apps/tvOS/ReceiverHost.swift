import AVFoundation
import Foundation
import Network
import Observation
import CastCore

@MainActor @Observable
final class ReceiverHost {
    private let legacyPairingForTests: Bool
    private(set) var approvalServer: ReceiverApprovalServer?
    private var approvalTrustStore: DeviceTrustStore?
    private(set) var hasMedia = false
    var pairedDevices: [TrustedDevice] { approvalTrustStore?.records ?? [] }
    var connectionMessage: String { approvalServer?.message ?? message }
    init(legacyPairingForTests: Bool = false) { self.legacyPairingForTests = legacyPairingForTests }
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
    private struct QueueEntry {
        let id = UUID()
        let url: URL
        let title: String
    }
    private var queue: [QueueEntry] = []
    private var currentIndex = 0
    private var endedItem: AVPlayerItem?
    private let recovery = StalledLoadRecovery()
    private var endObserver: NSObjectProtocol?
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
        guard !multiview.isActive, item === player.currentItem, item !== endedItem else { return }
        endedItem = item
        if currentIndex + 1 < queue.count { currentIndex += 1; loadCurrent() }
    }
    private func exitMultiview() {
        multiview.exit(preservingQueuePlayer: true)
        // Retrying the queue's tile hands its recovery to the tile, which is now gone.
        if player.currentItem?.status == .unknown { recoverCurrentIfStalled() }
        if let item = player.currentItem, item.status == .readyToPlay,
           item.duration.seconds.isFinite, player.currentTime().seconds >= item.duration.seconds {
            finishQueueItem(item)
        }
    }
    private func loadCurrent() {
        guard queue.indices.contains(currentIndex) else { player.replaceCurrentItem(with: nil); hasMedia = false; return }
        endedItem = nil
        player.isMuted = false
        player.replaceCurrentItem(with: AVPlayerItem(url: queue[currentIndex].url)); hasMedia = true; player.play()
        recoverCurrentIfStalled()
    }
    private func recoverCurrentIfStalled() {
        guard queue.indices.contains(currentIndex) else { return }
        let url = queue[currentIndex].url
        recovery.watch(player) { [weak self] in
            self?.player.replaceCurrentItem(with: AVPlayerItem(url: url)); self?.player.play()
        }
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
    private func startApproval() {
        do {
            let identity = try DeviceIdentity.load(namespace: "org.openscreen.tv.identity.v2")
            let trust = try DeviceTrustStore(namespace: "org.openscreen.tv.trust.v2")
            approvalTrustStore = trust
            let server = ReceiverApprovalServer(identity: identity, trustStore: trust, displayName: "OpenScreen TV")
            server.onCommand = { [weak self] command in
                guard let self else { return nil }
                self.execute(command)
                return self.status()
            }
            server.statusProvider = { [weak self] in self?.status() }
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
        } catch { message = "Could not prepare secure pairing. Try again." }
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
        approvalServer?.stop(); approvalServer = nil
        generation = UUID(); isListening = false; listener?.cancel(); listener = nil
        channels.forEach { $0.cancel() }; channels.removeAll()
        monitor?.cancel(); expiry?.cancel(); attempts = 0; secret = nil; code = ""
        multiview.exit(preservingQueuePlayer: false)
        recovery.cancel()
        player.isMuted = false
        player.pause(); player.replaceCurrentItem(with: nil); hasMedia = false
        message = "Pairing revoked"
    }
    func execute(_ command: ReceiverCommand) {
        guard command.isValid else { return }
        if multiview.isActive {
            switch command {
            case .next, .retryCurrent, .removeCurrent, .seek: return
            default: break
            }
        }
        switch command {
        case .load(let url, let title):
            multiview.exit(preservingQueuePlayer: false)
            player.isMuted = false
            queue = [QueueEntry(url: url, title: title)]; currentIndex = 0; loadCurrent()
        case .enqueue(let url, let title):
            guard queue.count < 100 else { return }
            queue.append(QueueEntry(url: url, title: title))
            if player.currentItem == nil && !multiview.isActive { currentIndex = queue.count - 1; loadCurrent() }
        case .addView(let url, let title):
            let primary: MultiviewTile?
            if queue.indices.contains(currentIndex), player.currentItem != nil {
                let entry = queue[currentIndex]
                primary = MultiviewTile(id: entry.id, url: entry.url, title: entry.title, player: player, usesQueuePlayer: true)
            } else { primary = nil }
            multiview.add(url: url, title: title, primary: primary)
        case .removeView(let id): multiview.remove(id)
        case .focusAudio(let id): multiview.focusAudio(id)
        case .expandView(let id): multiview.expand(id)
        case .restoreGrid: multiview.restoreGrid()
        case .retryView(let id): multiview.retry(id)
        case .exitMultiview: exitMultiview()
        case .next:
            if currentIndex + 1 < queue.count { currentIndex += 1; loadCurrent() }
        case .retryCurrent: loadCurrent()
        case .removeCurrent:
            guard queue.indices.contains(currentIndex) else { return }
            queue.remove(at: currentIndex)
            if currentIndex >= queue.count { currentIndex = max(0, queue.count - 1) }
            loadCurrent()
        case .play: if multiview.isActive { multiview.play() } else { player.play() }
        case .pause: if multiview.isActive { multiview.pause() } else { player.pause() }
        case .stop: recovery.cancel(); multiview.exit(preservingQueuePlayer: false); player.isMuted = false; player.pause(); player.replaceCurrentItem(with: nil)
        case .seek(let position):
            guard let duration = player.currentItem?.duration.seconds, duration.isFinite, position <= duration else { return }
            player.seek(to: CMTime(seconds: position, preferredTimescale: 600))
        case .status: break
        }
        hasMedia = player.currentItem != nil
    }
    func status() -> ReceiverStatus {
        var result = ReceiverPlaybackStatus.observe(player)
        result.multiviewLimit = MultiviewPlayback.limit
        if multiview.isActive {
            result.phase = "Multiview"
            result.message = nil
            result.duration = nil
            result.tiles = multiview.statuses()
            result.expandedTileID = multiview.expandedTileID
        }
        if let notice = multiview.notice { result.message = notice }
        result.queueCount = queue.count
        if queue.indices.contains(currentIndex) {
            result.currentTitle = queue[currentIndex].title
            result.currentID = queue[currentIndex].id
        }
        return result
    }
}
