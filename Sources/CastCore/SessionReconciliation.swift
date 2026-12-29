import Foundation

/// Explicit identity for a receiver-owned playback session.
public struct SessionID: Hashable, Codable, Sendable, CustomStringConvertible {
    public let rawValue: String

    public init(_ rawValue: String = UUID().uuidString) {
        self.rawValue = rawValue
    }

    public var isValid: Bool {
        !rawValue.isEmpty && rawValue.utf8.count <= 256
    }

    public var description: String { rawValue }
}

/// Explicit identity for a controller (sender) interacting with a session.
public struct ControllerID: Hashable, Codable, Sendable, CustomStringConvertible {
    public let rawValue: String

    public init(_ rawValue: String = UUID().uuidString) {
        self.rawValue = rawValue
    }

    public var isValid: Bool {
        !rawValue.isEmpty && rawValue.utf8.count <= 256
    }

    public var description: String { rawValue }
}

/// Unique idempotency token for a single controller command or takeover request.
public struct OperationID: Hashable, Codable, Sendable, CustomStringConvertible {
    public let rawValue: String

    public init(_ rawValue: String = UUID().uuidString) {
        self.rawValue = rawValue
    }

    public var isValid: Bool {
        !rawValue.isEmpty && rawValue.utf8.count <= 256
    }

    public var description: String { rawValue }
}

/// Monotonically increasing revision number owned by the receiver session.
public struct SessionRevision: Hashable, Comparable, Codable, Sendable, CustomStringConvertible {
    public let value: UInt64

    public static let initial = SessionRevision(0)

    public init(_ value: UInt64 = 0) {
        self.value = value
    }

    public func next() -> SessionRevision {
        SessionRevision(value < .max ? value + 1 : .max)
    }

    public static func < (lhs: SessionRevision, rhs: SessionRevision) -> Bool {
        lhs.value < rhs.value
    }

    public var description: String { "r\(value)" }
}

/// A versioned command envelope sent from a controller to the receiver session.
public struct SessionCommandEnvelope: Equatable, Codable, Sendable {
    public let sessionID: SessionID
    public let expectedRevision: SessionRevision?
    public let operationID: OperationID
    public let controllerID: ControllerID
    public let command: ReceiverCommand

    public init(
        sessionID: SessionID,
        expectedRevision: SessionRevision? = nil,
        operationID: OperationID = OperationID(),
        controllerID: ControllerID,
        command: ReceiverCommand
    ) {
        self.sessionID = sessionID
        self.expectedRevision = expectedRevision
        self.operationID = operationID
        self.controllerID = controllerID
        self.command = command
    }
}

/// Authoritative snapshot of a receiver-owned queue session.
public struct SessionSnapshot: Equatable, Sendable {
    public let sessionID: SessionID
    public let revision: SessionRevision
    public let activeControllerID: ControllerID?
    public let queue: PlaybackQueue
    public let positionSeconds: Double
    public let updatedAt: Date

    public init(
        sessionID: SessionID,
        revision: SessionRevision,
        activeControllerID: ControllerID?,
        queue: PlaybackQueue,
        positionSeconds: Double = 0,
        updatedAt: Date = Date()
    ) {
        self.sessionID = sessionID
        self.revision = revision
        self.activeControllerID = activeControllerID
        self.queue = queue
        self.positionSeconds = positionSeconds
        self.updatedAt = updatedAt
    }

    public static func == (lhs: SessionSnapshot, rhs: SessionSnapshot) -> Bool {
        lhs.sessionID == rhs.sessionID
            && lhs.revision == rhs.revision
            && lhs.activeControllerID == rhs.activeControllerID
            && lhs.queue.items == rhs.queue.items
            && lhs.queue.phase == rhs.queue.phase
            && lhs.positionSeconds == rhs.positionSeconds
            && lhs.updatedAt == rhs.updatedAt
    }
}

/// Reasons a receiver authority can reject a command or takeover.
public enum SessionRejectionReason: Equatable, Codable, Sendable {
    case invalidCommand
    case sessionMismatch(expected: SessionID, received: SessionID)
    case staleRevision(current: SessionRevision, expected: SessionRevision)
    case controllerConflict(activeController: ControllerID, requestingController: ControllerID)
}

/// Outcome of processing a command envelope on the receiver authority.
public enum SessionResponseOutcome: Equatable, Sendable {
    case applied
    case duplicate
    case rejected(SessionRejectionReason)
}

/// Response returned by the receiver authority for a command or status read.
public struct SessionResponse: Equatable, Sendable {
    public let snapshot: SessionSnapshot
    public let acknowledgedOperationID: OperationID?
    public let outcome: SessionResponseOutcome

    public init(
        snapshot: SessionSnapshot,
        acknowledgedOperationID: OperationID? = nil,
        outcome: SessionResponseOutcome
    ) {
        self.snapshot = snapshot
        self.acknowledgedOperationID = acknowledgedOperationID
        self.outcome = outcome
    }
}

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
        nextItemIDs.reserveCapacity(queue.items.count)
        nextReverse.reserveCapacity(queue.items.count)
        for item in queue.items {
            let assigned = existing[item.id] ?? UUID()
            nextItemIDs[item.id] = assigned
            nextReverse[assigned] = item.id
        }
        itemIDs = nextItemIDs
        candidateIDByItemID = nextReverse
    }

    private func position(ofItem id: UUID) -> Int? {
        guard let candidateID = candidateIDByItemID[id] else { return nil }
        return queue.items.firstIndex { $0.id == candidateID }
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
        let playingID = queue.items.indices.contains(playbackIndex) ? queue.items[playbackIndex].id : nil
        let playingWasPrivate = queue.items.indices.contains(playbackIndex) && queue.items[playbackIndex].isPrivate
        let publicItemsBefore = queue.items.prefix(playbackIndex).count { !$0.isPrivate }
        queue.removePrivateItems()
        if queue.items.count != previousCount {
            refreshItemIDs()
        }
        if let playingID, let newIndex = queue.items.firstIndex(where: { $0.id == playingID }) {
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
            let assignedID = UUID()
            itemIDs[candidate.id] = assignedID
            candidateIDByItemID[assignedID] = candidate.id
            playbackIndex = 0
            positionSeconds = 0
            return (true, true)

        case .enqueue(let url, let title, let isPrivate, let subtitles):
            let tracks = subtitles.compactMap(\.subtitleTrack)
            guard tracks.count == subtitles.count,
                  let candidate = try? MediaCandidate(url: url, pageURL: url, title: title, isPrivate: isPrivate, subtitles: tracks) else {
                return (false, false)
            }
            if queue.items.contains(where: { $0.id == candidate.id }) {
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
            }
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
            }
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

/// Connection lifecycle state tracked by a sender reconciler.
public enum SessionConnectionState: Equatable, Sendable {
    case disconnected
    case reconnecting
    case connected
}

/// Result of reconciling an incoming receiver response or status snapshot on the sender.
public enum ReconciliationResult: Equatable, Sendable {
    case accepted(SessionSnapshot)
    case ignoredStaleSession(expected: SessionID, received: SessionID)
    case ignoredStaleRevision(current: SessionRevision, received: SessionRevision)
    case conflict(activeController: ControllerID, snapshot: SessionSnapshot)
    case rejected(SessionRejectionReason, snapshot: SessionSnapshot)
}

/// Sender-side reconciler that enforces monotonic revisions, rejects stale responses,
/// and reads actual status on reconnect without replaying `.load` commands.
public struct SenderSessionReconciler: Sendable {
    public let controllerID: ControllerID
    public private(set) var connectionState: SessionConnectionState
    public private(set) var authoritativeSnapshot: SessionSnapshot?
    public private(set) var pendingOperations: [SessionCommandEnvelope] = []
    private let maxPendingOperations: Int

    public init(
        controllerID: ControllerID = ControllerID(),
        connectionState: SessionConnectionState = .connected,
        authoritativeSnapshot: SessionSnapshot? = nil,
        maxPendingOperations: Int = 256
    ) {
        self.controllerID = controllerID
        self.connectionState = connectionState
        self.authoritativeSnapshot = authoritativeSnapshot
        self.maxPendingOperations = max(1, maxPendingOperations)
    }

    /// Prepares an outbound command envelope bound to the current session and revision.
    public mutating func prepareCommand(
        _ command: ReceiverCommand,
        sessionID: SessionID,
        operationID: OperationID = OperationID()
    ) -> SessionCommandEnvelope {
        let envelope = SessionCommandEnvelope(
            sessionID: sessionID,
            expectedRevision: authoritativeSnapshot?.revision,
            operationID: operationID,
            controllerID: controllerID,
            command: command
        )
        if case .status = command {
            return envelope
        }
        pendingOperations.append(envelope)
        if pendingOperations.count > maxPendingOperations {
            pendingOperations.removeFirst(pendingOperations.count - maxPendingOperations)
        }
        return envelope
    }

    /// Marks the sender disconnected and drops any queued `.load` commands so they are never replayed on reconnect.
    public mutating func handleDisconnect() {
        connectionState = .disconnected
        dropPendingLoads()
    }

    /// Begins reconnection by returning a status read command rather than replaying `.load` commands.
    public mutating func beginReconnect(sessionID: SessionID, operationID: OperationID = OperationID()) -> SessionCommandEnvelope {
        connectionState = .reconnecting
        dropPendingLoads()
        return SessionCommandEnvelope(
            sessionID: sessionID,
            expectedRevision: nil,
            operationID: operationID,
            controllerID: controllerID,
            command: .status
        )
    }

    /// Reconciles an incoming response, rejecting stale sessions or older revisions.
    public mutating func reconcile(_ response: SessionResponse) -> ReconciliationResult {
        if let current = authoritativeSnapshot {
            if response.snapshot.sessionID != current.sessionID {
                // The receiver restarted: report it so the caller can decide to adoptSession(_:).
                if connectionState == .reconnecting, case .rejected(let reason) = response.outcome,
                   case .sessionMismatch(_, current.sessionID) = reason {
                    return .rejected(reason, snapshot: response.snapshot)
                }
                return .ignoredStaleSession(expected: current.sessionID, received: response.snapshot.sessionID)
            }
        }

        // An acknowledgement settles its operation even when the snapshot it carries is stale.
        if let ackID = response.acknowledgedOperationID {
            pendingOperations.removeAll { $0.operationID == ackID }
        }

        if let current = authoritativeSnapshot {
            if response.snapshot.revision < current.revision {
                return .ignoredStaleRevision(current: current.revision, received: response.snapshot.revision)
            }
            if response.snapshot.revision == current.revision,
               response.snapshot.updatedAt < current.updatedAt {
                return .ignoredStaleRevision(current: current.revision, received: response.snapshot.revision)
            }
        }

        switch response.outcome {
        case .applied, .duplicate:
            authoritativeSnapshot = response.snapshot
            if connectionState == .reconnecting {
                connectionState = .connected
            }
            return .accepted(response.snapshot)

        case .rejected(let reason):
            if case .sessionMismatch = reason {
                return .rejected(reason, snapshot: response.snapshot)
            }
            if authoritativeSnapshot == nil || response.snapshot.revision >= (authoritativeSnapshot?.revision ?? .initial) {
                authoritativeSnapshot = response.snapshot
            }
            if case .controllerConflict(let active, _) = reason {
                return .conflict(activeController: active, snapshot: response.snapshot)
            }
            return .rejected(reason, snapshot: response.snapshot)
        }
    }

    /// Explicitly adopts a new session snapshot (e.g., when attaching to a new receiver session).
    public mutating func adoptSession(_ snapshot: SessionSnapshot) {
        authoritativeSnapshot = snapshot
        connectionState = .connected
        pendingOperations.removeAll { $0.sessionID != snapshot.sessionID }
    }

    private mutating func dropPendingLoads() {
        pendingOperations.removeAll { envelope in
            if case .load = envelope.command {
                return true
            }
            return false
        }
    }
}

/// Decides when a controller's private session content (queue items and Multiview tiles) must be removed.
/// Pure so the receiver cannot wipe one controller's private content because another one left.
public enum PrivateSessionCleanupPolicy {
    /// A controller disconnected. `owner` is the active controller captured before ownership was released.
    /// Content owned by nobody is cleaned up too, since no controller remains to hold it.
    public static func shouldCleanUpOnDisconnect(disconnecting: ControllerID, owner: ControllerID?) -> Bool {
        owner == nil || owner == disconnecting
    }

    /// A controller took over the session. Private content of a different (or absent) previous owner
    /// is removed; a controller taking over its own session keeps its content.
    public static func shouldCleanUpOnTakeover(previousOwner: ControllerID?, newOwner: ControllerID) -> Bool {
        previousOwner != newOwner
    }
}

/// Where a sender command goes while the session identity may not be known yet.
public enum PreSessionCommandRoute: Equatable, Sendable {
    /// Wrap in session metadata and send through the serialised queue.
    case versioned
    /// Hold in the queue until the first session reply arrives.
    case hold
    /// The receiver never sends session replies, so send the bare command.
    case unversioned
}

/// Decides how to route commands issued before the first session reply.
/// The receiver also broadcasts bare status packets on its own schedule, so packet counts say nothing about
/// session support. A receiver is treated as legacy only when no session reply arrives within a timeout
/// after the sender asked for status.
public struct PreSessionCommandGate: Equatable, Sendable {
    public private(set) var sawSessionResponse = false
    public private(set) var receiverLacksSessions = false

    public init() {}

    public mutating func noteSessionResponse() {
        sawSessionResponse = true
        receiverLacksSessions = false
    }

    /// Call when the reply window for the initial status request has passed.
    public mutating func noteReplyTimeout() {
        if !sawSessionResponse { receiverLacksSessions = true }
    }

    public func route(sessionKnown: Bool) -> PreSessionCommandRoute {
        if sessionKnown { return .versioned }
        return receiverLacksSessions ? .unversioned : .hold
    }
}

/// Short user-facing text for a command the sender could not complete, or nil when no notice is needed.
public enum CommandDropNotice {
    public static func message(for reason: SessionRejectionReason) -> String? {
        switch reason {
        case .sessionMismatch: return "The TV restarted. Send that again."
        case .invalidCommand: return "The TV could not use that command."
        case .staleRevision: return "The TV changed before that arrived. Send that again."
        case .controllerConflict: return "Another phone is controlling this TV."
        }
    }
}
