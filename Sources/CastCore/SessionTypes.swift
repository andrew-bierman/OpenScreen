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
