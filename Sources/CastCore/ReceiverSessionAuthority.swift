import Foundation

/// Receiver-side authoritative state machine for queue revisions, deduplication, and controller ownership.
public struct ReceiverSessionAuthority: Sendable {
    private struct OperationKey: Hashable, Sendable {
        let controllerID: ControllerID
        let operationID: OperationID
    }

    public private(set) var sessionID: SessionID
    public private(set) var revision: SessionRevision
    public private(set) var activeControllerID: ControllerID?
    public private(set) var queue: PlaybackQueue
    /// Index of the item the receiver is playing. The queue keeps earlier items.
    public private(set) var playbackIndex: Int
    /// An ID survives a retry and ends with its item, so a repeated address gets a new one.
    private var itemIDs: [MediaCandidate.ID: UUID] = [:]
    private var candidateIDByItemID: [UUID: MediaCandidate.ID] = [:]
    /// O(1) lookup from item UUID to its current index in `queue.items`.
    private var indexByItemID: [UUID: Int] = [:]
    public private(set) var positionSeconds: Double
    public private(set) var lastUpdatedAt: Date

    private let maxRecordedOperations: Int
    private let maxQueueItems: Int
    private var processedRing: [OperationKey] = []
    private var processedRingCursor = 0
    private var processedOperations: Set<OperationKey> = []

    public init(
        sessionID: SessionID = SessionID(),
        initialRevision: SessionRevision = .initial,
        activeControllerID: ControllerID? = nil,
        queue: PlaybackQueue = PlaybackQueue(),
        positionSeconds: Double = 0,
        maxRecordedOperations: Int = 512,
        maxQueueItems: Int = 500,
        now: Date = Date()
    ) {
        self.sessionID = sessionID
        self.revision = initialRevision
        self.activeControllerID = activeControllerID
        self.queue = queue
        self.playbackIndex = 0
        self.positionSeconds = positionSeconds
        self.maxRecordedOperations = max(1, maxRecordedOperations)
        self.maxQueueItems = max(1, maxQueueItems)
        self.lastUpdatedAt = now
        refreshItemIDs()
    }

    public var currentItemID: UUID? { itemID(at: playbackIndex) }

    public func itemID(at index: Int) -> UUID? {
        queue.items.indices.contains(index) ? itemIDs[queue.items[index].id] : nil
    }

    private mutating func refreshItemIDs() {
        let existing = itemIDs
        var nextItemIDs: [MediaCandidate.ID: UUID] = [:]
        var nextReverse: [UUID: MediaCandidate.ID] = [:]
        var nextIndices: [UUID: Int] = [:]
        let count = queue.items.count
        nextItemIDs.reserveCapacity(count)
        nextReverse.reserveCapacity(count)
        nextIndices.reserveCapacity(count)
        for (index, item) in queue.items.enumerated() {
            let assigned = existing[item.id] ?? UUID()
            nextItemIDs[item.id] = assigned
            nextReverse[assigned] = item.id
            nextIndices[assigned] = index
        }
        itemIDs = nextItemIDs
        candidateIDByItemID = nextReverse
        indexByItemID = nextIndices
    }

    private mutating func reindexTail(startingAt startIndex: Int) {
        guard startIndex < queue.items.count else { return }
        for index in startIndex..<queue.items.count {
            if let uuid = itemIDs[queue.items[index].id] {
                indexByItemID[uuid] = index
            }
        }
    }

    private func position(ofItem id: UUID) -> Int? {
        indexByItemID[id]
    }

    public func snapshot(at now: Date? = nil) -> SessionSnapshot {
        SessionSnapshot(
            sessionID: sessionID,
            revision: revision,
            activeControllerID: activeControllerID,
            queue: queue,
            positionSeconds: positionSeconds,
            updatedAt: now ?? lastUpdatedAt
        )
    }

    /// Reads the authoritative status without mutating queue state, controller ownership, or revision.
    public func readStatus(at now: Date = Date()) -> SessionResponse {
        SessionResponse(
            snapshot: snapshot(at: now),
            acknowledgedOperationID: nil,
            outcome: .applied
        )
    }

    /// Processes a versioned command envelope with idempotent operation deduplication and ownership checks.
    public mutating func apply(
        _ envelope: SessionCommandEnvelope,
        claimController: Bool = true,
        at now: Date = Date()
    ) -> SessionResponse {
        guard envelope.sessionID.isValid, envelope.controllerID.isValid, envelope.operationID.isValid else {
            return SessionResponse(
                snapshot: snapshot(at: now),
                acknowledgedOperationID: envelope.operationID,
                outcome: .rejected(.invalidCommand)
            )
        }

        if envelope.sessionID != sessionID {
            return SessionResponse(
                snapshot: snapshot(at: now),
                acknowledgedOperationID: envelope.operationID,
                outcome: .rejected(.sessionMismatch(expected: sessionID, received: envelope.sessionID))
            )
        }

        guard envelope.command.isValid else {
            return SessionResponse(
                snapshot: snapshot(at: now),
                acknowledgedOperationID: envelope.operationID,
                outcome: .rejected(.invalidCommand)
            )
        }

        // Status reads are non-mutating, permitted for any controller, and never recorded in the dedup cache.
        if case .status = envelope.command {
            return SessionResponse(
                snapshot: snapshot(at: now),
                acknowledgedOperationID: envelope.operationID,
                outcome: .applied
            )
        }

        let opKey = OperationKey(controllerID: envelope.controllerID, operationID: envelope.operationID)
        if processedOperations.contains(opKey) {
            // Report current state: a retry must never hand the sender a superseded owner or queue.
            return SessionResponse(
                snapshot: snapshot(at: now),
                acknowledgedOperationID: envelope.operationID,
                outcome: .duplicate
            )
        }

        if let active = activeControllerID, active != envelope.controllerID {
            return SessionResponse(
                snapshot: snapshot(at: now),
                acknowledgedOperationID: envelope.operationID,
                outcome: .rejected(.controllerConflict(activeController: active, requestingController: envelope.controllerID))
            )
        }

        if let expectedRevision = envelope.expectedRevision, expectedRevision != revision {
            return SessionResponse(
                snapshot: snapshot(at: now),
                acknowledgedOperationID: envelope.operationID,
                outcome: .rejected(.staleRevision(current: revision, expected: expectedRevision))
            )
        }

        let mutationResult = applyMutation(envelope.command)
        guard mutationResult.isValid else {
            return SessionResponse(
                snapshot: snapshot(at: now),
                acknowledgedOperationID: envelope.operationID,
                outcome: .rejected(.invalidCommand)
            )
        }

        // Only an accepted command from an identified controller may claim an unowned session.
        // Local playback advances pass claimController: false so they do not invent an owner.
        if claimController, activeControllerID == nil {
            activeControllerID = envelope.controllerID
        }

        if mutationResult.didMutate {
            revision = revision.next()
            lastUpdatedAt = now
        }

        let response = SessionResponse(
            snapshot: snapshot(at: now),
            acknowledgedOperationID: envelope.operationID,
            outcome: .applied
        )
        record(opKey)
        return response
    }

    /// Non-mutating admission check that mirrors `apply`'s session, validity, ownership, and revision
    /// rules. Returns a rejection, or nil when `apply` would accept the envelope. Callers use it when
    /// they must refuse or acknowledge a command without mutating the queue.
    public func preflightRejection(_ envelope: SessionCommandEnvelope, at now: Date = Date()) -> SessionResponse? {
        func rejected(_ reason: SessionRejectionReason) -> SessionResponse {
            SessionResponse(snapshot: snapshot(at: now), acknowledgedOperationID: envelope.operationID, outcome: .rejected(reason))
        }
        guard envelope.sessionID.isValid, envelope.controllerID.isValid, envelope.operationID.isValid,
              envelope.command.isValid else { return rejected(.invalidCommand) }
        if envelope.sessionID != sessionID {
            return rejected(.sessionMismatch(expected: sessionID, received: envelope.sessionID))
        }
        if let active = activeControllerID, active != envelope.controllerID {
            return rejected(.controllerConflict(activeController: active, requestingController: envelope.controllerID))
        }
        if let expectedRevision = envelope.expectedRevision, expectedRevision != revision {
            return rejected(.staleRevision(current: revision, expected: expectedRevision))
        }
        return nil
    }

    /// Acknowledges a command that was admitted but intentionally not applied (for example queue
    /// navigation while Multiview owns playback). It changes no state and does not claim ownership.
    public func acknowledgeWithoutApplying(_ envelope: SessionCommandEnvelope, at now: Date = Date()) -> SessionResponse {
        preflightRejection(envelope, at: now) ?? SessionResponse(
            snapshot: snapshot(at: now),
            acknowledgedOperationID: envelope.operationID,
            outcome: .applied
        )
    }

    /// Explicitly transfers active controller ownership and advances the session revision.
    public mutating func takeover(
        by controllerID: ControllerID,
        sessionID targetSessionID: SessionID,
        operationID: OperationID = OperationID(),
        at now: Date = Date()
    ) -> SessionResponse {
        guard targetSessionID.isValid, controllerID.isValid, operationID.isValid else {
            return SessionResponse(
                snapshot: snapshot(at: now),
                acknowledgedOperationID: operationID,
                outcome: .rejected(.invalidCommand)
            )
        }

        if targetSessionID != sessionID {
            return SessionResponse(
                snapshot: snapshot(at: now),
                acknowledgedOperationID: operationID,
                outcome: .rejected(.sessionMismatch(expected: sessionID, received: targetSessionID))
            )
        }

        let opKey = OperationKey(controllerID: controllerID, operationID: operationID)
        if processedOperations.contains(opKey) {
            return SessionResponse(
                snapshot: snapshot(at: now),
                acknowledgedOperationID: operationID,
                outcome: .duplicate
            )
        }

        activeControllerID = controllerID
        revision = revision.next()
        lastUpdatedAt = now

        let response = SessionResponse(
            snapshot: snapshot(at: now),
            acknowledgedOperationID: operationID,
            outcome: .applied
        )
        record(opKey)
        return response
    }

    /// Transitions the queue to disconnected without clearing queued items.
    public mutating func markDisconnected(at now: Date = Date()) {
        queue.disconnect()
        revision = revision.next()
        lastUpdatedAt = now
    }

    /// Releases active controller ownership so another paired controller can claim the session.
    public mutating func releaseOwnership(ifHeldBy controllerID: ControllerID? = nil, at now: Date = Date()) {
        guard let activeControllerID else { return }
        if let controllerID, activeControllerID != controllerID { return }
        self.activeControllerID = nil
        revision = revision.next()
        lastUpdatedAt = now
    }

    /// Moves the playback cursor without dropping earlier queue items.
    public mutating func selectPlaybackIndex(_ index: Int, at now: Date = Date()) {
        guard queue.items.indices.contains(index), index != playbackIndex else { return }
        playbackIndex = index
        positionSeconds = 0
        queue.setPhase(.loading)
        revision = revision.next()
        lastUpdatedAt = now
    }

    /// Removes all private items from the queue and resets playback position if the playing item was removed.
    public mutating func removePrivateItems(at now: Date = Date()) {
        let previousCount = queue.items.count
        let playingUUID = currentItemID
        let playingWasPrivate = queue.items.indices.contains(playbackIndex) && queue.items[playbackIndex].isPrivate
        let publicItemsBefore = queue.items.prefix(playbackIndex).count { !$0.isPrivate }
        queue.removePrivateItems()
        if queue.items.count != previousCount {
            refreshItemIDs()
        }
        if let playingUUID, let newIndex = indexByItemID[playingUUID] {
            playbackIndex = newIndex
        } else {
            // Continue with the item that followed the removed one, or the last one left.
            playbackIndex = max(0, min(publicItemsBefore, queue.items.count - 1))
        }
        if queue.items.count != previousCount {
            if playingWasPrivate { positionSeconds = 0 }
            revision = revision.next()
            lastUpdatedAt = now
        }
    }

    private mutating func applyMutation(_ command: ReceiverCommand) -> (isValid: Bool, didMutate: Bool) {
        switch command {
        case .load(let url, let title, let isPrivate, let subtitles):
            let tracks = subtitles.compactMap(\.subtitleTrack)
            guard tracks.count == subtitles.count,
                  let candidate = try? MediaCandidate(url: url, pageURL: url, title: title, isPrivate: isPrivate, subtitles: tracks) else {
                return (false, false)
            }
            queue.clear()
            queue.enqueue(candidate)
            queue.setPhase(.loading)
            itemIDs.removeAll(keepingCapacity: true)
            candidateIDByItemID.removeAll(keepingCapacity: true)
            indexByItemID.removeAll(keepingCapacity: true)
            let assignedID = UUID()
            itemIDs[candidate.id] = assignedID
            candidateIDByItemID[assignedID] = candidate.id
            indexByItemID[assignedID] = 0
            playbackIndex = 0
            positionSeconds = 0
            return (true, true)

        case .enqueue(let url, let title, let isPrivate, let subtitles):
            let tracks = subtitles.compactMap(\.subtitleTrack)
            guard tracks.count == subtitles.count,
                  let candidate = try? MediaCandidate(url: url, pageURL: url, title: title, isPrivate: isPrivate, subtitles: tracks) else {
                return (false, false)
            }
            if itemIDs[candidate.id] != nil {
                return (true, false)
            }
            guard queue.items.count < maxQueueItems else {
                return (false, false)
            }
            let inserted = queue.enqueue(candidate)
            if inserted {
                let assignedID = UUID()
                itemIDs[candidate.id] = assignedID
                candidateIDByItemID[assignedID] = candidate.id
                indexByItemID[assignedID] = queue.items.count - 1
            }
            return (true, inserted)

        case .play:
            if queue.items.indices.contains(playbackIndex) {
                queue.setPhase(.playing)
                return (true, true)
            }
            return (true, false)

        case .pause:
            if queue.items.indices.contains(playbackIndex) {
                queue.setPhase(.paused)
                return (true, true)
            }
            return (true, false)

        case .stop:
            queue.clear()
            itemIDs.removeAll(keepingCapacity: true)
            candidateIDByItemID.removeAll(keepingCapacity: true)
            indexByItemID.removeAll(keepingCapacity: true)
            playbackIndex = 0
            positionSeconds = 0
            return (true, true)

        case .next:
            guard playbackIndex + 1 < queue.items.count else { return (true, false) }
            playbackIndex += 1
            positionSeconds = 0
            queue.setPhase(.loading)
            return (true, true)

        case .removeCurrent:
            guard queue.items.indices.contains(playbackIndex) else { return (true, false) }
            let removedCandidateID = queue.items[playbackIndex].id
            queue.remove(id: removedCandidateID)
            if let removedUUID = itemIDs.removeValue(forKey: removedCandidateID) {
                candidateIDByItemID.removeValue(forKey: removedUUID)
                indexByItemID.removeValue(forKey: removedUUID)
            }
            reindexTail(startingAt: playbackIndex)
            if queue.items.isEmpty {
                playbackIndex = 0
            } else if playbackIndex >= queue.items.count {
                playbackIndex = queue.items.count - 1
            }
            positionSeconds = 0
            if !queue.items.isEmpty { queue.setPhase(.loading) }
            return (true, true)

        case .playItem(let id):
            // The item may just have gone, and the current one keeps playing where it is.
            guard let index = position(ofItem: id), index != playbackIndex else { return (true, false) }
            playbackIndex = index
            positionSeconds = 0
            queue.setPhase(.loading)
            return (true, true)

        case .removeItem(let id):
            guard let index = position(ofItem: id) else { return (true, false) }
            if index == playbackIndex { return applyMutation(.removeCurrent) }
            let removedCandidateID = queue.items[index].id
            queue.remove(id: removedCandidateID)
            if let removedUUID = itemIDs.removeValue(forKey: removedCandidateID) {
                candidateIDByItemID.removeValue(forKey: removedUUID)
                indexByItemID.removeValue(forKey: removedUUID)
            }
            reindexTail(startingAt: index)
            if index < playbackIndex { playbackIndex -= 1 }
            return (true, true)

        case .selectSubtitle(let index, let itemID):
            guard itemID == currentItemID else { return (true, false) }
            if let index, !queue.items[playbackIndex].subtitles.indices.contains(index) { return (false, false) }
            return (true, true)

        case .retryCurrent:
            if queue.items.indices.contains(playbackIndex) {
                queue.setPhase(.loading)
                return (true, true)
            }
            return (true, false)

        case .seek(let seconds):
            guard seconds.isFinite && seconds >= 0 && seconds <= 31_536_000 else {
                return (false, false)
            }
            positionSeconds = seconds
            return (true, true)

        case .addView, .removeView, .focusAudio, .expandView, .retryView, .restoreGrid, .exitMultiview, .status:
            return (true, true)
        }
    }

    private mutating func record(_ key: OperationKey) {
        processedOperations.insert(key)
        if processedRing.count < maxRecordedOperations {
            processedRing.append(key)
        } else {
            let evicted = processedRing[processedRingCursor]
            processedOperations.remove(evicted)
            processedRing[processedRingCursor] = key
            processedRingCursor = (processedRingCursor + 1) % maxRecordedOperations
        }
    }
}
