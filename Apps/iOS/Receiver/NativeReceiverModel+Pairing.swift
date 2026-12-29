import Foundation
import Network
import CastCore

extension NativeReceiverModel {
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
                    if self.connected && !self.hasPrivateSources { self.lostTV = (fingerprint: fingerprint, name: Self.name(destination)) }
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
        if lostTV != nil { lostTV = nil }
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
            if lostTV?.fingerprint == fingerprint {
                lostTV = nil
                isFindingLostTV = false
            }
            message = "TV forgotten. Select it and approve on the TV to reconnect."
        } catch { message = "Could not forget this TV. Unlock your phone and try again." }
    }

    func closePrivateSession() { if hasPrivateSources { cancelPairing() } }

    func cancelPairing() {
        resetConnection()
        lostTV = nil
        message = "Disconnected. Your selected source is retained."
    }

    func cancelPendingApproval() { if awaitingApproval { cancelPairing() } }

    func fail(_ message: String) { resetConnection(); self.message = message }

    func resetConnection() {
        reconciler.handleDisconnect()
        commandQueue.removeAll()
        inFlightCommand = nil
        preSessionGate = PreSessionCommandGate()
        sessionReplyDeadline?.cancel()
        pendingDropNotice = nil
        requestID = nil
        isFindingLostTV = false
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
}
