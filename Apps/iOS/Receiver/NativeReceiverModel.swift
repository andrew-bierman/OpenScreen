import Foundation
import Network
import Observation
import CastCore

@MainActor @Observable
final class NativeReceiverModel {
    enum Mode { case approval, legacyTest }
    typealias IdentityLoader = @Sendable (String) throws -> DeviceIdentity
    typealias TrustRecordsLoader = @Sendable (String, Bool) throws -> [TrustedDevice]
    var destinations: [NWBrowser.Result] = []
    var message = "Searching for TVs on your local network…"
    // Retained only for isolated V1 transport regression tests, never exposed in product UI.
    var code = ""
    var selected: NWBrowser.Result?
    private(set) var connected = false
    private(set) var awaitingApproval = false
    private(set) var hasPrivateSources = false
    private(set) var hasControllerConflict = false
    var status: ReceiverStatus?
    private(set) var seek = RemoteSeekState()
    @ObservationIgnored private var isDraggingSeek = false
    @ObservationIgnored private var draggedItemID: UUID?
    private let mode: Mode
    private let identityNamespace: String
    private let trustNamespace: String
    private let inMemoryTrust: Bool
    private let injectedIdentity: DeviceIdentity?
    private let identityLoader: IdentityLoader
    private let trustRecordsLoader: TrustRecordsLoader
    private var trust: DeviceTrustStore?
    private var trustLoad: Task<[TrustedDevice], Error>?
    private var discoveryDeadline: Task<Void, Never>?
    private var approvalDeadline: Task<Void, Never>?
    private var sessionReplyDeadline: Task<Void, Never>?
    /// Shown in place of status text until the next command, so the 1 Hz status broadcasts do not erase it.
    private var pendingDropNotice: String?
    private var browser: NWBrowser?
    private var discoveryID = UUID()
    private var channel: SecureReceiverChannel?
    private var requestID: UUID?
    private var accepted = false
    private var accepting = false
    private var pendingStatus: ReceiverPacket?
    private var selectedFingerprint: String?
    private(set) var reconciler = SenderSessionReconciler()
    private var sessionID: SessionID?
    private var preSessionGate = PreSessionCommandGate()
    private var commandQueue: [(command: ReceiverCommand, isPrivate: Bool, takeover: Bool)] = []
    private var inFlightCommand: (envelope: SessionCommandEnvelope, isPrivate: Bool, takeover: Bool, retriesRemaining: Int)?

    init(mode: Mode = .approval,
         identityNamespace: String = "org.openscreen.phone.identity.v2",
         trustNamespace: String = "org.openscreen.phone.trust.v2",
         inMemoryTrust: Bool = false,
         trustStore: DeviceTrustStore? = nil,
         identity: DeviceIdentity? = nil,
         identityLoader: @escaping IdentityLoader = { try DeviceIdentity.load(namespace: $0) },
         trustRecordsLoader: @escaping TrustRecordsLoader = { try DeviceTrustStore.loadRecords(namespace: $0, inMemory: $1) }) {
        self.mode = mode
        self.identityNamespace = identityNamespace
        self.trustNamespace = trustNamespace
        self.inMemoryTrust = inMemoryTrust
        self.injectedIdentity = identity
        self.identityLoader = identityLoader
        self.trustRecordsLoader = trustRecordsLoader
        if let trustStore {
            self.trust = trustStore
        } else if mode == .approval {
            beginLoadingTrust()
        }
    }

    /// Launch must not block the main actor on Keychain reads, so trust is loaded off-main and
    /// published when ready; `finishConnect` awaits the same task before deciding reconnect state.
    private func beginLoadingTrust() {
        let namespace = trustNamespace
        let inMemory = inMemoryTrust
        let loader = trustRecordsLoader
        let task = Task { () throws -> [TrustedDevice] in
            try await Task.detached(priority: .userInitiated) {
                try loader(namespace, inMemory)
            }.value
        }
        trustLoad = task
        Task { [weak self] in
            do {
                let records = try await task.value
                guard let self, self.trust == nil else { return }
                self.trust = try DeviceTrustStore(namespace: namespace, preloadedRecords: records, inMemory: inMemory)
            } catch {
                guard let self, self.trust == nil else { return }
                self.message = "Unable to read secure pairing information. Unlock your phone and try again."
            }
        }
    }

    private func resolvedTrust() async throws -> DeviceTrustStore {
        if let trust { return trust }
        let namespace = trustNamespace
        let inMemory = inMemoryTrust
        let records: [TrustedDevice]
        if let trustLoad {
            records = try await trustLoad.value
        } else {
            let loader = trustRecordsLoader
            records = try await Task.detached(priority: .userInitiated) {
                try loader(namespace, inMemory)
            }.value
        }
        let store = try DeviceTrustStore(namespace: namespace, preloadedRecords: records, inMemory: inMemory)
        if trust == nil { trust = store }
        return store
    }

    func search() {
        stopDiscovery()
        destinations = []
        if !awaitingApproval && !connected { message = "Searching for TVs on your local network…" }
        let generation = UUID()
        discoveryID = generation
        let service = mode == .approval ? ReceiverWire.approvalService : ReceiverWire.service
        let browser = NWBrowser(for: .bonjourWithTXTRecord(type: service, domain: nil), using: .tcp)
        browser.browseResultsChangedHandler = { [weak self] results, _ in
            Task { @MainActor in
                guard let self, self.discoveryID == generation else { return }
                self.destinations = results.sorted { Self.name($0).localizedStandardCompare(Self.name($1)) == .orderedAscending }
                guard !self.awaitingApproval && !self.connected else { return }
                self.message = results.isEmpty ? "No TVs found. Open OpenScreen on Apple TV, use the same Wi-Fi, and allow Local Network access in Settings." : "Choose your TV. Approve the first connection on its screen."
            }
        }
        browser.stateUpdateHandler = { [weak self] state in
            if case .failed = state {
                Task { @MainActor in
                    guard let self, self.discoveryID == generation, !self.awaitingApproval && !self.connected else { return }
                    self.message = "Discovery failed. Check Wi-Fi and Local Network access in Settings, then search again."
                }
            }
        }
        self.browser = browser
        browser.start(queue: .main)
        discoveryDeadline = Task { [weak self] in
            try? await Task.sleep(for: .seconds(8))
            guard !Task.isCancelled, let self, self.discoveryID == generation,
                  self.destinations.isEmpty, !self.awaitingApproval && !self.connected else { return }
            self.message = "No TVs found. Open OpenScreen on Apple TV, use the same Wi-Fi, and allow Local Network access in Settings. Then search again."
        }
    }

    func connect(to destination: NWBrowser.Result) {
        guard mode == .approval else { selected = destination; return }
        resetConnection()
        selected = destination
        guard let fingerprint = Self.fingerprint(destination) else {
            message = "This TV does not advertise a supported identity. Update OpenScreen on the TV and search again."
            return
        }
        let request = UUID()
        requestID = request
        selectedFingerprint = fingerprint
        awaitingApproval = true
        message = "Connecting to TV. Approve this phone on its screen."
        if let injectedIdentity {
            Task { [weak self] in
                await self?.finishConnect(with: injectedIdentity, fingerprint: fingerprint, destination: destination, request: request)
            }
            return
        }
        let namespace = identityNamespace
        let loader = identityLoader
        Task { [weak self] in
            let identity = await Task.detached(priority: .userInitiated) {
                try? loader(namespace)
            }.value
            guard let self, self.requestID == request, self.awaitingApproval else { return }
            guard let identity else {
                self.fail("Unable to securely save or read pairing information. Unlock your phone and try again.")
                return
            }
            await self.finishConnect(with: identity, fingerprint: fingerprint, destination: destination, request: request)
        }
    }

    private func finishConnect(with identity: DeviceIdentity, fingerprint: String, destination: NWBrowser.Result, request: UUID) async {
        guard self.requestID == request, self.awaitingApproval else { return }
        do {
            let trust = try await resolvedTrust()
            guard self.requestID == request, self.awaitingApproval else { return }
            if reconciler.controllerID.rawValue != identity.fingerprint {
                reconciler = SenderSessionReconciler(
                    controllerID: ControllerID(identity.fingerprint),
                    connectionState: .reconnecting,
                    authoritativeSnapshot: reconciler.authoritativeSnapshot
                )
            }
            let remembered = trust.contains(fingerprint: fingerprint)
            let parameters = SecureReceiverChannel.approvalParameters(identity: identity, expectedPeerFingerprint: fingerprint)
            let channel = SecureReceiverChannel(connection: NWConnection(to: destination.endpoint, using: parameters))
            self.channel = channel
            selectedFingerprint = fingerprint
            awaitingApproval = true
            message = remembered ? "Reconnecting to TV…" : "Connecting to TV. Approve this phone on its screen."
            channel.onState = { [weak self, weak channel] state in
                guard let self, let channel, self.channel === channel, self.requestID == request else { return }
                if state == "Connected" {
                    guard channel.peerFingerprint == fingerprint else { self.fail("TV identity did not match. Search again or forget the previous pairing."); return }
                    channel.send(ReceiverPacket(hello: PairingHello(requestID: request, displayName: "OpenScreen phone", requiresApproval: !remembered)))
                } else {
                    self.fail("Connection ended. Select your TV to reconnect.")
                }
            }
            channel.onPacket = { [weak self, weak channel] packet in
                guard let self, let channel, self.channel === channel, self.requestID == request else { return }
                self.receive(packet, from: channel, request: request, fingerprint: fingerprint)
            }
            channel.start()
            approvalDeadline = Task { [weak self, weak channel] in
                try? await Task.sleep(for: .seconds(45))
                guard !Task.isCancelled, let self, self.channel === channel, self.requestID == request, !self.connected else { return }
                self.fail("TV approval timed out. Select the TV to try again.")
            }
        } catch {
            fail("Unable to securely save or read pairing information. Unlock your phone and try again.")
        }
    }

    private func receive(_ packet: ReceiverPacket, from channel: SecureReceiverChannel, request: UUID, fingerprint: String) {
        guard packet.command == nil, packet.hello == nil, channel.peerFingerprint == fingerprint else {
            fail("Unexpected pairing response. Select your TV to try again."); return
        }
        if let response = packet.approval {
            guard packet.status == nil, !accepted, !accepting, response.isValid,
                  response.requestID == request, response.receiverFingerprint == fingerprint else {
                fail("Unexpected pairing response. Select your TV to try again."); return
            }
            switch response.decision {
            case .waiting:
                message = "Approve this phone on your TV."
            case .accepted:
                guard let trust else { fail("Pairing information could not be saved. Try again."); return }
                accepting = true
                let name = response.name
                Task { [weak self, weak channel] in
                    do {
                        try await trust.rememberAsync(fingerprint: fingerprint, name: name)
                        guard let self, let channel, self.channel === channel, self.requestID == request,
                              self.awaitingApproval, !self.accepted else { return }
                        self.accept(channel: channel)
                    } catch {
                        guard let self, let channel, self.channel === channel, self.requestID == request else { return }
                        self.accepting = false
                        self.fail("Pairing information could not be saved. Try again.")
                    }
                }
            case .declined:
                fail("Connection declined on the TV. Select it to request approval again.")
            case .busy:
                fail("The TV is handling another approval. Try again shortly.")
            }
            return
        }
        if accepting {
            guard packet.status != nil else {
                fail("TV sent data before approval. Select it to try again."); return
            }
            if pendingStatus?.sessionResponse != nil && packet.sessionResponse == nil { return }
            pendingStatus = packet
            return
        }
        guard accepted, let status = packet.status else {
            fail("TV sent data before approval. Select it to try again."); return
        }
        applyStatus(packet, status: status)
    }

    private func applyStatus(_ packet: ReceiverPacket, status: ReceiverStatus) {
        approvalDeadline?.cancel()
        awaitingApproval = false
        connected = true
        if status.currentID != self.status?.currentID { seek = RemoteSeekState() }
        seek.receive(position: status.position, at: Date())
        self.status = status
        message = pendingDropNotice ?? status.message ?? "Connected to \(selected.map(Self.name) ?? "TV")"
        if let sessionWire = packet.sessionResponse {
            preSessionGate.noteSessionResponse()
            sessionReplyDeadline?.cancel()
            reconcileSessionResponse(sessionWire, status: status)
        }
        flushHeldCommandsIfReady()
    }

    private func accept(channel: SecureReceiverChannel) {
        accepting = false
        accepted = true
        message = "Approved. Waiting for TV status…"
        if let existingSessionID = sessionID {
            let envelope = reconciler.beginReconnect(sessionID: existingSessionID)
            channel.send(ReceiverPacket(
                command: .status,
                sessionCommand: SessionCommandMetadata(
                    sessionID: existingSessionID,
                    expectedRevision: nil,
                    operationID: envelope.operationID
                )
            ))
        } else {
            channel.send(ReceiverPacket(command: .status))
        }
        startSessionReplyDeadline(for: channel)
        if let pending = pendingStatus {
            pendingStatus = nil
            if let status = pending.status { applyStatus(pending, status: status) }
        }
    }

    private func reconcileSessionResponse(_ wire: SessionResponseWire, status: ReceiverStatus) {
        let response = wire.toSessionResponse(
            queue: reconciler.authoritativeSnapshot?.queue ?? PlaybackQueue(),
            positionSeconds: status.position
        )
        let result = reconciler.reconcile(response)
        switch result {
        case .accepted(let snapshot):
            sessionID = snapshot.sessionID
            if snapshot.activeControllerID == nil || snapshot.activeControllerID == reconciler.controllerID {
                if hasControllerConflict {
                    hasControllerConflict = false
                    pendingDropNotice = nil
                    message = status.message ?? "Connected to \(selected.map(Self.name) ?? "TV")"
                }
            }
            if inFlightCommand?.envelope.operationID == response.acknowledgedOperationID {
                inFlightCommand = nil
            }
            dispatchNextCommand()
        case .rejected(let reason, let snapshot):
            if case .sessionMismatch = reason {
                reconciler.adoptSession(snapshot)
                sessionID = snapshot.sessionID
                hasControllerConflict = false
                if let inFlight = inFlightCommand,
                   inFlight.envelope.operationID == response.acknowledgedOperationID
                    || inFlight.envelope.sessionID != snapshot.sessionID {
                    inFlightCommand = nil
                    notifyDropped(reason)
                }
                dispatchNextCommand()
            } else if case .staleRevision = reason,
                      let inFlight = inFlightCommand,
                      inFlight.envelope.operationID == response.acknowledgedOperationID,
                      inFlight.retriesRemaining > 0,
                      let activeSessionID = sessionID,
                      let channel, connected {
                let retried = reconciler.prepareCommand(inFlight.envelope.command, sessionID: activeSessionID)
                inFlightCommand = (retried, inFlight.isPrivate, inFlight.takeover, inFlight.retriesRemaining - 1)
                channel.send(ReceiverPacket(
                    command: retried.command,
                    sessionCommand: SessionCommandMetadata(
                        sessionID: retried.sessionID,
                        expectedRevision: retried.expectedRevision,
                        operationID: retried.operationID,
                        takeover: inFlight.takeover
                    )
                ))
            } else if inFlightCommand?.envelope.operationID == response.acknowledgedOperationID {
                inFlightCommand = nil
                notifyDropped(reason)
                dispatchNextCommand()
            }
        case .conflict(let active, _):
            hasControllerConflict = true
            notifyDropped(.controllerConflict(activeController: active, requestingController: reconciler.controllerID))
            if inFlightCommand?.envelope.operationID == response.acknowledgedOperationID {
                inFlightCommand = nil
                dispatchNextCommand()
            }
        case .ignoredStaleSession, .ignoredStaleRevision:
            break
        }
    }

    // The V1 PSK entry point is available solely to existing transport regression tests.
    func pair() {
        guard mode == .legacyTest else { message = "Select a nearby TV and approve on its screen."; return }
        guard let selected, let key = PairingSecret.decode(code) else { message = "Invalid legacy test credential."; return }
        resetConnection()
        let channel = SecureReceiverChannel(connection: NWConnection(to: selected.endpoint, using: SecureReceiverChannel.parameters(key: key)))
        self.channel = channel
        channel.onState = { [weak self, weak channel] state in
            guard let self, self.channel === channel else { return }
            self.connected = state == "Connected"
            self.message = state
            if self.connected { self.code = ""; channel?.send(ReceiverPacket(command: .status)) }
        }
        channel.onPacket = { [weak self, weak channel] packet in
            guard let self, self.channel === channel, let status = packet.status else { return }
            self.status = status
            self.message = status.message ?? "TV reports: \(status.phase)"
        }
        channel.start()
    }

    func send(_ command: ReceiverCommand, isPrivate: Bool = false) {
        send(command, isPrivate: isPrivate, takeover: false)
    }

    /// Sends load/enqueue with at most 16 subtitle tracks, dropping trailing tracks until the
    /// encoded command fits one frame. The media itself always loads; if even the command
    /// without subtitles cannot be sent, the user is told and nothing is sent.
    func sendSource(_ candidate: MediaCandidate, enqueue: Bool) {
        func build(_ subtitles: [ReceiverSubtitle]) -> ReceiverCommand {
            enqueue
                ? .enqueue(candidate.url, title: candidate.title, isPrivate: candidate.isPrivate, subtitles: subtitles)
                : .load(candidate.url, title: candidate.title, isPrivate: candidate.isPrivate, subtitles: subtitles)
        }
        let bare = build([])
        let tooLong = candidate.url.absoluteString.utf8.count > 8192
            || (ReceiverWireLimit.encodedSize(of: bare).map { $0 > ReceiverWireLimit.maximum - ReceiverWireLimit.envelopeReserve } ?? true)
        if tooLong { message = "That link is too long to send to the TV."; return }
        guard bare.isValid else { message = "That link cannot be sent to the TV."; return }
        // One invalid track must not wipe the others.
        let all = candidate.subtitles.map(ReceiverSubtitle.init(track:)).filter { $0.subtitleTrack != nil }
        let kept = SubtitleFetchPolicy.trimmed(all) { ReceiverWireLimit.fits(build($0)) }
        send(build(kept), isPrivate: candidate.isPrivate)
    }

    /// A drag sends one seek, when it ends. VoiceOver may change the value without a drag, and that is sent at once.
    /// The TV can move on under the finger. The rest of that drag must not seek the next video.
    func changeSeek(to position: Double) {
        if isDraggingSeek, draggedItemID != status?.currentID { return }
        seek.drag(to: position)
        if !isDraggingSeek { releaseSeek() }
    }

    func seekDragChanged(isDragging: Bool) {
        isDraggingSeek = isDragging
        if isDragging { draggedItemID = status?.currentID }
        if !isDragging { releaseSeek() }
    }

    private func releaseSeek() {
        if let target = seek.release(at: Date()) { send(.seek(target)) }
    }

    func skip(by seconds: Double) {
        guard let duration = SeekBounds.range(duration: status?.duration)?.upperBound else { return }
        send(.seek(seek.skip(by: seconds, duration: duration, at: Date())))
    }

    func sendWithTakeover(_ command: ReceiverCommand, isPrivate: Bool = false) {
        send(command, isPrivate: isPrivate, takeover: true)
    }

    func takeoverControl() {
        sendWithTakeover(.status)
    }

    private func send(_ command: ReceiverCommand, isPrivate: Bool, takeover: Bool) {
        guard connected, let channel else { return }
        pendingDropNotice = nil
        switch command {
        case .playItem, .removeItem, .selectSubtitle:
            guard status?.supportsItemCommands == true else { return }
        case .load: hasPrivateSources = isPrivate
        case .addView, .enqueue: hasPrivateSources = hasPrivateSources || isPrivate
        default: break
        }
        // The legacy test pairing never receives session replies, so it always sends bare commands.
        if mode == .legacyTest || preSessionGate.route(sessionKnown: sessionID != nil) == .unversioned {
            channel.send(ReceiverPacket(command: command))
            return
        }
        // Held (no session yet) or versioned: both serialise through the queue; held commands flush after the first session reply.
        commandQueue.append((command, isPrivate, takeover))
        dispatchNextCommand()
    }

    /// A receiver that never answers the initial status request with a session reply predates session support.
    private func startSessionReplyDeadline(for channel: SecureReceiverChannel) {
        sessionReplyDeadline?.cancel()
        sessionReplyDeadline = Task { [weak self, weak channel] in
            try? await Task.sleep(for: .seconds(2))
            guard !Task.isCancelled, let self, self.channel === channel, self.connected else { return }
            self.preSessionGate.noteReplyTimeout()
            self.flushHeldCommandsIfReady()
        }
    }

    private func notifyDropped(_ reason: SessionRejectionReason) {
        if let notice = CommandDropNotice.message(for: reason) { pendingDropNotice = notice; message = notice }
    }

    /// Sends commands held before the first session reply, bare when the receiver has no session support.
    private func flushHeldCommandsIfReady() {
        switch preSessionGate.route(sessionKnown: sessionID != nil) {
        case .hold: break
        case .versioned: dispatchNextCommand()
        case .unversioned:
            guard let channel else { return }
            let held = commandQueue
            commandQueue.removeAll()
            for item in held { channel.send(ReceiverPacket(command: item.command)) }
        }
    }

    private func dispatchNextCommand() {
        guard inFlightCommand == nil,
              !commandQueue.isEmpty,
              let channel, connected,
              let activeSessionID = sessionID
        else { return }
        let next = commandQueue.removeFirst()
        let envelope = reconciler.prepareCommand(next.command, sessionID: activeSessionID)
        inFlightCommand = (envelope, next.isPrivate, next.takeover, 2)
        channel.send(ReceiverPacket(
            command: envelope.command,
            sessionCommand: SessionCommandMetadata(
                sessionID: envelope.sessionID,
                expectedRevision: envelope.expectedRevision,
                operationID: envelope.operationID,
                takeover: next.takeover
            )
        ))
    }

    var rememberedTVs: [TrustedDevice] { trust?.records ?? [] }

    func forgetSelectedTV() {
        guard let fingerprint = selectedFingerprint else { return }
        forgetTV(fingerprint: fingerprint)
    }

    func forgetTV(fingerprint: String) {
        do {
            guard let trust else { throw DeviceTrustError.invalidRecord }
            try trust.forget(fingerprint: fingerprint)
            if selectedFingerprint == fingerprint { resetConnection() }
            message = "TV forgotten. Select it and approve on the TV to reconnect."
        } catch { message = "Could not forget this TV. Unlock your phone and try again." }
    }

    func closePrivateSession() { if hasPrivateSources { cancelPairing() } }
    func cancelPairing() {
        resetConnection()
        message = "Disconnected. Your selected source is retained."
    }
    func cancelPendingApproval() { if awaitingApproval { cancelPairing() } }
    private func fail(_ message: String) { resetConnection(); self.message = message }
    private func resetConnection() {
        reconciler.handleDisconnect()
        commandQueue.removeAll()
        inFlightCommand = nil
        preSessionGate = PreSessionCommandGate()
        sessionReplyDeadline?.cancel()
        pendingDropNotice = nil
        requestID = nil
        accepted = false
        accepting = false
        pendingStatus = nil
        approvalDeadline?.cancel()
        let oldChannel = channel
        channel = nil
        oldChannel?.cancel()
        connected = false
        awaitingApproval = false
        code = ""
        status = nil
        seek = RemoteSeekState()
        isDraggingSeek = false
        hasPrivateSources = false
        hasControllerConflict = false
    }
    func stopDiscovery() {
        discoveryID = UUID()
        discoveryDeadline?.cancel()
        browser?.cancel()
        browser = nil
    }
    static func name(_ result: NWBrowser.Result) -> String {
        if case .service(let name, _, _, _) = result.endpoint { return name }
        return "Local TV"
    }
    static func fingerprint(_ result: NWBrowser.Result) -> String? {
        guard case .bonjour(let record) = result.metadata,
              let id = record.dictionary["id"], id.count == 64,
              id.allSatisfy({ "0123456789abcdef".contains($0) }) else { return nil }
        return id
    }
    static func identityHint(_ result: NWBrowser.Result) -> String {
        fingerprint(result).map { String($0.prefix(6)).uppercased() } ?? "Unavailable"
    }
}
