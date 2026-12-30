import Foundation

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
    /// O(1) membership index avoiding linear scans on status/duplicate/foreign acknowledgements.
    private var pendingOperationIDs: Set<OperationID> = []
    /// Tracks queued `.load` envelopes so disconnect/reconnect can skip scanning when none are pending.
    private var pendingLoadCount = 0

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
        pendingOperationIDs.insert(operationID)
        if case .load = command {
            pendingLoadCount += 1
        }
        if pendingOperations.count > maxPendingOperations {
            pendingOperations.removeFirst(pendingOperations.count - maxPendingOperations)
            rebuildPendingIndexes()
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
        if let ackID = response.acknowledgedOperationID, pendingOperationIDs.remove(ackID) != nil {
            pendingOperations.removeAll { envelope in
                guard envelope.operationID == ackID else { return false }
                if case .load = envelope.command {
                    pendingLoadCount = max(0, pendingLoadCount - 1)
                }
                return true
            }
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
        if !pendingOperations.isEmpty {
            pendingOperations.removeAll { $0.sessionID != snapshot.sessionID }
            rebuildPendingIndexes()
        }
    }

    private mutating func dropPendingLoads() {
        guard pendingLoadCount > 0 else { return }
        pendingOperations.removeAll { envelope in
            if case .load = envelope.command {
                return true
            }
            return false
        }
        rebuildPendingIndexes()
    }

    private mutating func rebuildPendingIndexes() {
        pendingOperationIDs.removeAll(keepingCapacity: true)
        pendingLoadCount = 0
        for envelope in pendingOperations {
            pendingOperationIDs.insert(envelope.operationID)
            if case .load = envelope.command {
                pendingLoadCount += 1
            }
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
