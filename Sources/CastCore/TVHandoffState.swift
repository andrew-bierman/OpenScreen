import Foundation

/// Privacy-safe summary of playback state on a registered TV endpoint.
/// Never stores or logs raw signed URLs.
public struct TVPlaybackSummary: Equatable, Sendable, CustomStringConvertible, CustomDebugStringConvertible {
    public let phase: PlaybackPhase
    public let title: String?
    public let safeURLDisplay: String?
    public let positionSeconds: TimeInterval
    public let durationSeconds: TimeInterval?
    public let isPrivate: Bool
    public let queueCount: Int
    public let isMuted: Bool

    public static let idle = TVPlaybackSummary()

    public init(
        phase: PlaybackPhase = .idle,
        title: String? = nil,
        safeURLDisplay: String? = nil,
        positionSeconds: TimeInterval = 0,
        durationSeconds: TimeInterval? = nil,
        isPrivate: Bool = false,
        queueCount: Int = 0,
        isMuted: Bool = false
    ) {
        self.phase = phase
        self.title = title
        self.safeURLDisplay = safeURLDisplay
        self.positionSeconds = positionSeconds.isFinite ? max(0, positionSeconds) : 0
        if let durationSeconds, durationSeconds.isFinite, durationSeconds >= 0 {
            self.durationSeconds = durationSeconds
        } else {
            self.durationSeconds = nil
        }
        self.isPrivate = isPrivate
        self.queueCount = max(0, queueCount)
        self.isMuted = isMuted
    }

    /// Returns a cleared idle summary that strips all private playback metadata while preserving mute state.
    public func redactedForPrivateClear() -> TVPlaybackSummary {
        TVPlaybackSummary(
            phase: .idle,
            title: nil,
            safeURLDisplay: nil,
            positionSeconds: 0,
            durationSeconds: nil,
            isPrivate: false,
            queueCount: 0,
            isMuted: isMuted
        )
    }

    public var description: String {
        let safeTitle = isPrivate ? "<private>" : (title ?? "none")
        let safeHost = isPrivate ? "<private>" : (safeURLDisplay ?? "none")
        return "TVPlaybackSummary(phase: \(phase), title: \(safeTitle), host: \(safeHost), queue: \(queueCount), muted: \(isMuted))"
    }

    public var debugDescription: String { description }
}

/// Registered receiver endpoint tracked by `MultiTVCoordinator`.
public struct TVEndpointRecord: Identifiable, Equatable, Sendable, CustomStringConvertible, CustomDebugStringConvertible {
    public let id: String
    public var name: String
    public var room: String?
    public var capabilities: ReceiverCapabilities
    public var lastHeartbeat: Date
    public var isPaired: Bool
    public var isReachable: Bool
    public var activeControllerID: ControllerID?
    public var playbackSummary: TVPlaybackSummary

    public init(
        id: String,
        name: String,
        room: String? = nil,
        capabilities: ReceiverCapabilities = .appleTV,
        lastHeartbeat: Date = Date(),
        isPaired: Bool = true,
        isReachable: Bool = true,
        activeControllerID: ControllerID? = nil,
        playbackSummary: TVPlaybackSummary = .idle
    ) {
        self.id = id
        self.name = name
        let trimmedRoom = room?.trimmingCharacters(in: .whitespacesAndNewlines)
        self.room = (trimmedRoom?.isEmpty == false) ? trimmedRoom : nil
        self.capabilities = capabilities
        self.lastHeartbeat = lastHeartbeat
        self.isPaired = isPaired
        self.isReachable = isReachable
        self.activeControllerID = activeControllerID
        self.playbackSummary = playbackSummary
    }

    public func isStale(at now: Date, threshold: TimeInterval) -> Bool {
        !isReachable || now.timeIntervalSince(lastHeartbeat) > threshold
    }

    public func isExpired(at now: Date, threshold: TimeInterval) -> Bool {
        now.timeIntervalSince(lastHeartbeat) > threshold
    }

    public var description: String {
        "TVEndpointRecord(id: \(id), name: \(name), room: \(room ?? "unassigned"), paired: \(isPaired), reachable: \(isReachable), playback: \(playbackSummary))"
    }

    public var debugDescription: String { description }
}

/// Validated plan for handing off active playback from one TV to another.
public struct HandoffPlan: Identifiable, Equatable, Sendable, CustomStringConvertible, CustomDebugStringConvertible {
    public let id: UUID
    public let sourceTVID: String
    public let targetTVID: String
    public let media: MediaCandidate
    public let resumePositionSeconds: TimeInterval
    public let wasPlaying: Bool
    public let controllerID: ControllerID
    public let createdAt: Date

    public init(
        id: UUID = UUID(),
        sourceTVID: String,
        targetTVID: String,
        media: MediaCandidate,
        resumePositionSeconds: TimeInterval,
        wasPlaying: Bool,
        controllerID: ControllerID,
        createdAt: Date = Date()
    ) {
        self.id = id
        self.sourceTVID = sourceTVID
        self.targetTVID = targetTVID
        self.media = media
        self.resumePositionSeconds = resumePositionSeconds.isFinite ? max(0, resumePositionSeconds) : 0
        self.wasPlaying = wasPlaying
        self.controllerID = controllerID
        self.createdAt = createdAt
    }

    public var description: String {
        "HandoffPlan(id: \(id.uuidString), from: \(sourceTVID), to: \(targetTVID), media: \(media.safeDescription), at: \(Int(resumePositionSeconds))s, playing: \(wasPlaying))"
    }

    public var debugDescription: String { description }
}

/// Deterministic lifecycle phases for a live TV-to-TV playback handoff.
public enum HandoffPhase: Equatable, Sendable {
    case idle
    case preparing(HandoffPlan)
    case transferring(HandoffPlan)
    case verifying(HandoffPlan)
    case completed(HandoffPlan)
    case failed(plan: HandoffPlan?, error: MultiTVError)

    public var plan: HandoffPlan? {
        switch self {
        case .idle:
            return nil
        case .preparing(let plan),
             .transferring(let plan),
             .verifying(let plan),
             .completed(let plan):
            return plan
        case .failed(let plan, _):
            return plan
        }
    }

    public var isInProgress: Bool {
        switch self {
        case .preparing, .transferring, .verifying:
            return true
        case .idle, .completed, .failed:
            return false
        }
    }

    public var label: String {
        switch self {
        case .idle: return "idle"
        case .preparing: return "preparing"
        case .transferring: return "transferring"
        case .verifying: return "verifying"
        case .completed: return "completed"
        case .failed: return "failed"
        }
    }
}

/// Typed errors returned by `MultiTVCoordinator`.
public enum MultiTVError: Error, Equatable, Sendable {
    case unknownTV(String)
    case staleTV(String)
    case unpairedTarget(String)
    case sameSourceAndTarget(String)
    case privateMediaBlocked
    case capabilityUnsupported(targetTVID: String, kind: MediaKind)
    case controllerConflict(tvID: String, activeController: ControllerID, requestingController: ControllerID)
    case handoffAlreadyInProgress
    case invalidHandoffTransition(current: String, attempted: String)
    case invalidPosition
}

/// Explicit control actions that can be fanned out to a room group without implying synchronized AV playback.
public enum RoomFanOutCommand: String, Equatable, Codable, Sendable, CaseIterable {
    case pauseAll
    case muteAll
    case stopAll
}

/// Explicit result of planning a room-group control fan-out.
public struct RoomFanOutPlan: Equatable, Sendable {
    public let command: RoomFanOutCommand
    public let room: String?
    public let targetTVIDs: [String]
    public let skippedStaleTVIDs: [String]
    public let skippedConflictedTVIDs: [String]
    public let clearedPrivateTVIDs: [String]

    public init(
        command: RoomFanOutCommand,
        room: String?,
        targetTVIDs: [String],
        skippedStaleTVIDs: [String],
        skippedConflictedTVIDs: [String],
        clearedPrivateTVIDs: [String]
    ) {
        self.command = command
        self.room = room
        self.targetTVIDs = targetTVIDs
        self.skippedStaleTVIDs = skippedStaleTVIDs
        self.skippedConflictedTVIDs = skippedConflictedTVIDs
        self.clearedPrivateTVIDs = clearedPrivateTVIDs
    }
}

/// Observable coordination events emitted by `MultiTVCoordinator`.
public enum MultiTVEvent: Equatable, Sendable {
    case registeredTV(tvID: String)
    case updatedHeartbeat(tvID: String)
    case evictedExpiredTVs(tvIDs: [String])
    case revokedTV(tvID: String)
    case activeTVChanged(from: String?, to: String?)
    case privateMediaCleared(tvID: String)
    case handoffPhaseChanged(HandoffPhase)
    case roomFanOutPlanned(RoomFanOutPlan)
}
