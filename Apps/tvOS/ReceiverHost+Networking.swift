import AVFoundation
import Foundation
import Network
import CastCore

extension ReceiverHost {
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
                MainActor.assumeIsolated {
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
                MainActor.assumeIsolated {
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
                    guard !self.channels.isEmpty else { continue }
                    let packet = ReceiverPacket(status: self.status())
                    self.channels.forEach { $0.send(packet) }
                }
            }
        } catch { message = "Receiver could not start. Retry on your local network." }
    }

    /// Identity generation signs a certificate and touches the Keychain, so it must not run on the
    /// main actor at launch; identity and persisted trust load concurrently off-main so startup
    /// minimizes Keychain latency before starting the listener.
    private func startApproval() {
        let token = generation
        let identityLoader = identityLoader
        let trustRecordsLoader = trustRecordsLoader
        message = "Starting receiver"
        Task { [weak self] in
            do {
                async let identity = Task.detached(priority: .userInitiated) {
                    try identityLoader("org.openscreen.tv.identity.v2")
                }.value
                async let records = Task.detached(priority: .userInitiated) {
                    try trustRecordsLoader("org.openscreen.tv.trust.v2")
                }.value
                let (loadedIdentity, loadedRecords) = try await (identity, records)
                guard let self, self.generation == token else { return }
                let trust = try DeviceTrustStore(namespace: "org.openscreen.tv.trust.v2", preloadedRecords: loadedRecords)
                self.installApprovalServer(identity: loadedIdentity, trust: trust)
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
        player.pause(); player.replaceCurrentItem(with: nil); setHasMedia(false)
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

    func removePrivateItemsAndStopIfNeeded() {
        let leaveMultiview = multiview.removePrivateTiles()
        let currentWasPrivate = currentCandidate?.isPrivate == true
        sessionAuthority.removePrivateItems()
        if currentWasPrivate {
            clearSubtitles()
            player.pause()
            player.replaceCurrentItem(with: nil)
            setHasMedia(false)
            if !sessionAuthority.queue.items.isEmpty {
                // The grid does not show the queue player, so starting it now would play unseen audio.
                if multiview.isActive { queueLoadDeferred = true } else { loadCurrent() }
            }
        }
        if leaveMultiview { exitMultiview() }
    }
}
