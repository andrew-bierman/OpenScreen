import Foundation
import CastCore

extension NativeReceiverModel {
    func reconcileSessionResponse(_ wire: SessionResponseWire, status: ReceiverStatus) {
        let response = wire.toSessionResponse(
            queue: reconciler.authoritativeSnapshot?.queue ?? PlaybackQueue(),
            positionSeconds: status.position
        )
        let result = reconciler.reconcile(response)
        switch result {
        case .accepted(let snapshot):
            if sessionID != snapshot.sessionID { sessionID = snapshot.sessionID }
            if snapshot.activeControllerID == nil || snapshot.activeControllerID == reconciler.controllerID {
                if hasControllerConflict {
                    hasControllerConflict = false
                    if pendingDropNotice != nil { pendingDropNotice = nil }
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
                if sessionID != snapshot.sessionID { sessionID = snapshot.sessionID }
                if hasControllerConflict { hasControllerConflict = false }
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
        if candidate.subtitles.isEmpty {
            send(bare, isPrivate: candidate.isPrivate)
            return
        }
        // One invalid track must not wipe the others.
        let all = candidate.subtitles.map(ReceiverSubtitle.init(track:)).filter { $0.subtitleTrack != nil }
        if all.isEmpty {
            send(bare, isPrivate: candidate.isPrivate)
            return
        }
        let kept = SubtitleFetchPolicy.trimmed(all) { ReceiverWireLimit.fits(build($0)) }
        send(build(kept), isPrivate: candidate.isPrivate)
    }

    /// A drag sends one seek, when it ends. VoiceOver may change the value without a drag, and that is sent at once.
    /// The TV can move on under the finger. The rest of that drag must not seek the next video.
    func changeSeek(to position: Double) {
        if isDraggingSeek, draggedItemID != status?.currentID {
            seek.cancelDrag()
            return
        }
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
        if pendingDropNotice != nil { pendingDropNotice = nil }
        switch command {
        case .playItem, .removeItem, .selectSubtitle:
            guard status?.supportsItemCommands == true else { return }
        case .load:
            if hasPrivateSources != isPrivate { hasPrivateSources = isPrivate }
        case .addView, .enqueue:
            if isPrivate && !hasPrivateSources { hasPrivateSources = true }
        default: break
        }
        // The legacy test pairing never receives session replies, so it always sends bare commands.
        if mode == .legacyTest || preSessionGate.route(sessionKnown: sessionID != nil) == .unversioned {
            channel.send(ReceiverPacket(command: command))
            return
        }
        // Held (no session yet) or versioned: both serialise through the queue; held commands flush after the first session reply.
        // Coalesce consecutive queued seeks so rapid skips or scrubbing only transmit the latest target position.
        SeekCommandCoalescer.append(
            (command, isPrivate, takeover),
            to: &commandQueue,
            command: { $0.command },
            canCoalesce: { $0.isPrivate == $1.isPrivate && $0.takeover == $1.takeover }
        )
        dispatchNextCommand()
    }

    /// A receiver that never answers the initial status request with a session reply predates session support.
    func startSessionReplyDeadline(for channel: SecureReceiverChannel) {
        sessionReplyDeadline?.cancel()
        sessionReplyDeadline = Task { [weak self, weak channel] in
            try? await Task.sleep(for: .seconds(2))
            guard !Task.isCancelled, let self, self.channel === channel, self.connected else { return }
            self.preSessionGate.noteReplyTimeout()
            self.flushHeldCommandsIfReady()
        }
    }

    func notifyDropped(_ reason: SessionRejectionReason) {
        if let notice = CommandDropNotice.message(for: reason) { pendingDropNotice = notice; message = notice }
    }

    /// Sends commands held before the first session reply, bare when the receiver has no session support.
    func flushHeldCommandsIfReady() {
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

    func dispatchNextCommand() {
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
}
