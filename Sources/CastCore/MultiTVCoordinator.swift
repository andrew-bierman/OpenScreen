import Foundation

/// Pure Swift 6 multi-TV fleet registry, active-target coordinator, live playback handoff
/// state machine, and explicit room-group control fan-out planner.
///
/// Distinct from single-screen tiled Multiview: each TV owns an independent playback session,
/// target selection is always explicit, private media is never transferred across TVs, and
/// no synchronized multi-room AV playback is implied.
public struct MultiTVCoordinator: Equatable, Sendable {
    public static let defaultStaleThreshold: TimeInterval = 15
    public static let defaultExpiryThreshold: TimeInterval = 60
    public static let maxEventLogEntries = 64

    public let staleThreshold: TimeInterval
    public let expiryThreshold: TimeInterval

    public private(set) var endpoints: [String: TVEndpointRecord]
    public private(set) var activeTVID: String?
    public private(set) var handoffPhase: HandoffPhase
    public private(set) var recentEvents: [MultiTVEvent]

    public init(
        staleThreshold: TimeInterval = defaultStaleThreshold,
        expiryThreshold: TimeInterval = defaultExpiryThreshold,
        endpoints: [TVEndpointRecord] = [],
        activeTVID: String? = nil
    ) {
        let safeStale = staleThreshold.isFinite && staleThreshold > 0 ? staleThreshold : Self.defaultStaleThreshold
        let safeExpiry = expiryThreshold.isFinite && expiryThreshold >= safeStale
            ? expiryThreshold
            : max(safeStale, Self.defaultExpiryThreshold)
        self.staleThreshold = safeStale
        self.expiryThreshold = safeExpiry

        var map: [String: TVEndpointRecord] = [:]
        map.reserveCapacity(endpoints.count)
        for endpoint in endpoints {
            map[endpoint.id] = endpoint
        }
        self.endpoints = map
        self.activeTVID = activeTVID.flatMap { map[$0] != nil ? $0 : nil }
        self.handoffPhase = .idle
        self.recentEvents = []
    }

    // MARK: - Queries

    public var orderedEndpoints: [TVEndpointRecord] {
        endpoints.values.sorted { lhs, rhs in
            let lhsRoom = lhs.room ?? ""
            let rhsRoom = rhs.room ?? ""
            if lhsRoom != rhsRoom {
                if lhsRoom.isEmpty { return false }
                if rhsRoom.isEmpty { return true }
                return lhsRoom.localizedCaseInsensitiveCompare(rhsRoom) == .orderedAscending
            }
            if lhs.name != rhs.name {
                return lhs.name.localizedCaseInsensitiveCompare(rhs.name) == .orderedAscending
            }
            return lhs.id < rhs.id
        }
    }

    public var activeEndpoint: TVEndpointRecord? {
        activeTVID.flatMap { endpoints[$0] }
    }

    public var rooms: [String] {
        var seen: Set<String> = []
        var list: [String] = []
        for endpoint in orderedEndpoints {
            guard let room = endpoint.room else { continue }
            let key = room.lowercased()
            if seen.insert(key).inserted {
                list.append(room)
            }
        }
        return list
    }

    public func isStale(tvID: String, at now: Date = Date()) -> Bool {
        guard let record = endpoints[tvID] else { return true }
        return record.isStale(at: now, threshold: staleThreshold)
    }

    public func onlineEndpoints(at now: Date = Date()) -> [TVEndpointRecord] {
        orderedEndpoints.filter { !$0.isStale(at: now, threshold: staleThreshold) }
    }

    public func staleEndpoints(at now: Date = Date()) -> [TVEndpointRecord] {
        orderedEndpoints.filter { $0.isStale(at: now, threshold: staleThreshold) }
    }

    // MARK: - Registry & Heartbeats

    @discardableResult
    public mutating func register(_ record: TVEndpointRecord) -> MultiTVEvent {
        endpoints[record.id] = record
        let event = MultiTVEvent.registeredTV(tvID: record.id)
        appendEvent(event)
        return event
    }

    @discardableResult
    public mutating func updateHeartbeat(
        tvID: String,
        at now: Date = Date(),
        isReachable: Bool = true,
        playbackSummary: TVPlaybackSummary? = nil
    ) throws -> MultiTVEvent {
        guard var record = endpoints[tvID] else {
            throw MultiTVError.unknownTV(tvID)
        }
        record.lastHeartbeat = now
        record.isReachable = isReachable
        if let playbackSummary {
            record.playbackSummary = playbackSummary
        }
        endpoints[tvID] = record
        let event = MultiTVEvent.updatedHeartbeat(tvID: tvID)
        appendEvent(event)
        return event
    }

    @discardableResult
    public mutating func setActiveController(
        _ controllerID: ControllerID?,
        for tvID: String
    ) throws -> TVEndpointRecord {
        guard var record = endpoints[tvID] else {
            throw MultiTVError.unknownTV(tvID)
        }
        record.activeControllerID = controllerID
        endpoints[tvID] = record
        return record
    }

    /// Evicts endpoints whose heartbeat has exceeded `expiryThreshold`, scrubbing private state first.
    @discardableResult
    public mutating func pruneExpired(at now: Date = Date()) -> [String] {
        let expiredIDs = orderedEndpoints
            .filter { $0.isExpired(at: now, threshold: expiryThreshold) }
            .map(\.id)
        guard !expiredIDs.isEmpty else { return [] }

        for id in expiredIDs {
            if endpoints[id]?.playbackSummary.isPrivate == true {
                appendEvent(.privateMediaCleared(tvID: id))
            }
            endpoints.removeValue(forKey: id)
            if activeTVID == id {
                activeTVID = nil
                appendEvent(.activeTVChanged(from: id, to: nil))
            }
            if handoffPhase.isInProgress, let plan = handoffPhase.plan,
               plan.sourceTVID == id || plan.targetTVID == id {
                handoffPhase = .failed(plan: plan, error: .staleTV(id))
                appendEvent(.handoffPhaseChanged(handoffPhase))
            }
        }
        appendEvent(.evictedExpiredTVs(tvIDs: expiredIDs))
        return expiredIDs
    }

    /// Revokes trust/registration for `tvID`, immediately scrubbing private media state and cancelling active handoffs.
    @discardableResult
    public mutating func revoke(tvID: String) -> [MultiTVEvent] {
        guard let existing = endpoints.removeValue(forKey: tvID) else { return [] }
        var emitted: [MultiTVEvent] = []

        if existing.playbackSummary.isPrivate {
            let clearEvent = MultiTVEvent.privateMediaCleared(tvID: tvID)
            appendEvent(clearEvent)
            emitted.append(clearEvent)
        }
        if activeTVID == tvID {
            activeTVID = nil
            let changeEvent = MultiTVEvent.activeTVChanged(from: tvID, to: nil)
            appendEvent(changeEvent)
            emitted.append(changeEvent)
        }
        if handoffPhase.isInProgress, let plan = handoffPhase.plan,
           plan.sourceTVID == tvID || plan.targetTVID == tvID {
            handoffPhase = .failed(plan: plan, error: .unknownTV(tvID))
            let phaseEvent = MultiTVEvent.handoffPhaseChanged(handoffPhase)
            appendEvent(phaseEvent)
            emitted.append(phaseEvent)
        }

        let revokeEvent = MultiTVEvent.revokedTV(tvID: tvID)
        appendEvent(revokeEvent)
        emitted.append(revokeEvent)
        return emitted
    }

    // MARK: - Active TV Selection & Private Cleanup

    /// Explicitly selects `tvID` as the active target TV for `controllerID`.
    /// Scrubs private playback metadata from the previously active TV when switching away.
    @discardableResult
    public mutating func selectActiveTV(
        _ tvID: String,
        controllerID: ControllerID,
        forceTakeover: Bool = false,
        at now: Date = Date()
    ) throws -> [MultiTVEvent] {
        guard var target = endpoints[tvID] else {
            throw MultiTVError.unknownTV(tvID)
        }
        guard !target.isStale(at: now, threshold: staleThreshold) else {
            throw MultiTVError.staleTV(tvID)
        }
        guard target.isPaired else {
            throw MultiTVError.unpairedTarget(tvID)
        }
        if let activeController = target.activeControllerID,
           activeController != controllerID,
           !forceTakeover {
            throw MultiTVError.controllerConflict(
                tvID: tvID,
                activeController: activeController,
                requestingController: controllerID
            )
        }

        var emitted: [MultiTVEvent] = []
        let previousTVID = activeTVID

        if let previousTVID, previousTVID != tvID,
           var previous = endpoints[previousTVID],
           previous.playbackSummary.isPrivate {
            previous.playbackSummary = previous.playbackSummary.redactedForPrivateClear()
            endpoints[previousTVID] = previous
            let clearEvent = MultiTVEvent.privateMediaCleared(tvID: previousTVID)
            appendEvent(clearEvent)
            emitted.append(clearEvent)
        }

        target.activeControllerID = controllerID
        endpoints[tvID] = target
        activeTVID = tvID

        if previousTVID != tvID {
            let changeEvent = MultiTVEvent.activeTVChanged(from: previousTVID, to: tvID)
            appendEvent(changeEvent)
            emitted.append(changeEvent)
        }
        return emitted
    }

    // MARK: - Live Playback Handoff

    /// Validates and builds a deterministic `HandoffPlan` from `sourceTVID` to `targetTVID`.
    public func planHandoff(
        from sourceTVID: String,
        to targetTVID: String,
        media: MediaCandidate,
        resumePositionSeconds: TimeInterval,
        wasPlaying: Bool,
        controllerID: ControllerID,
        forceTakeover: Bool = false,
        at now: Date = Date()
    ) throws -> HandoffPlan {
        guard !handoffPhase.isInProgress else {
            throw MultiTVError.handoffAlreadyInProgress
        }
        guard sourceTVID != targetTVID else {
            throw MultiTVError.sameSourceAndTarget(sourceTVID)
        }
        guard let source = endpoints[sourceTVID] else {
            throw MultiTVError.unknownTV(sourceTVID)
        }
        guard let target = endpoints[targetTVID] else {
            throw MultiTVError.unknownTV(targetTVID)
        }
        guard !target.isStale(at: now, threshold: staleThreshold) else {
            throw MultiTVError.staleTV(targetTVID)
        }
        guard target.isPaired else {
            throw MultiTVError.unpairedTarget(targetTVID)
        }
        guard !media.isPrivate, !source.playbackSummary.isPrivate else {
            throw MultiTVError.privateMediaBlocked
        }
        guard target.capabilities.supports(media.kind) else {
            throw MultiTVError.capabilityUnsupported(targetTVID: targetTVID, kind: media.kind)
        }
        if let activeController = target.activeControllerID,
           activeController != controllerID,
           !forceTakeover {
            throw MultiTVError.controllerConflict(
                tvID: targetTVID,
                activeController: activeController,
                requestingController: controllerID
            )
        }
        guard resumePositionSeconds.isFinite, resumePositionSeconds >= 0 else {
            throw MultiTVError.invalidPosition
        }

        return HandoffPlan(
            sourceTVID: sourceTVID,
            targetTVID: targetTVID,
            media: media,
            resumePositionSeconds: resumePositionSeconds,
            wasPlaying: wasPlaying,
            controllerID: controllerID,
            createdAt: now
        )
    }

    /// Starts a live handoff using a validated `HandoffPlan` (`idle`/`completed`/`failed` -> `preparing`).
    @discardableResult
    public mutating func beginHandoff(
        _ plan: HandoffPlan,
        forceTakeover: Bool = false,
        at now: Date = Date()
    ) throws -> HandoffPhase {
        if plan.media.isPrivate || endpoints[plan.sourceTVID]?.playbackSummary.isPrivate == true {
            if var source = endpoints[plan.sourceTVID], source.playbackSummary.isPrivate {
                source.playbackSummary = source.playbackSummary.redactedForPrivateClear()
                endpoints[plan.sourceTVID] = source
                appendEvent(.privateMediaCleared(tvID: plan.sourceTVID))
            }
            throw MultiTVError.privateMediaBlocked
        }

        _ = try planHandoff(
            from: plan.sourceTVID,
            to: plan.targetTVID,
            media: plan.media,
            resumePositionSeconds: plan.resumePositionSeconds,
            wasPlaying: plan.wasPlaying,
            controllerID: plan.controllerID,
            forceTakeover: forceTakeover,
            at: now
        )

        handoffPhase = .preparing(plan)
        appendEvent(.handoffPhaseChanged(handoffPhase))
        return handoffPhase
    }

    /// Advances an active handoff from `preparing` -> `transferring`.
    @discardableResult
    public mutating func advanceHandoffToTransferring() throws -> HandoffPhase {
        guard case .preparing(let plan) = handoffPhase else {
            throw MultiTVError.invalidHandoffTransition(
                current: handoffPhase.label,
                attempted: "transferring"
            )
        }
        handoffPhase = .transferring(plan)
        appendEvent(.handoffPhaseChanged(handoffPhase))
        return handoffPhase
    }

    /// Advances an active handoff from `transferring` -> `verifying`.
    @discardableResult
    public mutating func advanceHandoffToVerifying() throws -> HandoffPhase {
        guard case .transferring(let plan) = handoffPhase else {
            throw MultiTVError.invalidHandoffTransition(
                current: handoffPhase.label,
                attempted: "verifying"
            )
        }
        handoffPhase = .verifying(plan)
        appendEvent(.handoffPhaseChanged(handoffPhase))
        return handoffPhase
    }

    /// Completes a `verifying` handoff, updating source/target playback summaries and switching `activeTVID`.
    @discardableResult
    public mutating func completeHandoff(at now: Date = Date()) throws -> HandoffPhase {
        guard case .verifying(let plan) = handoffPhase else {
            throw MultiTVError.invalidHandoffTransition(
                current: handoffPhase.label,
                attempted: "completed"
            )
        }
        guard var target = endpoints[plan.targetTVID] else {
            handoffPhase = .failed(plan: plan, error: .unknownTV(plan.targetTVID))
            appendEvent(.handoffPhaseChanged(handoffPhase))
            throw MultiTVError.unknownTV(plan.targetTVID)
        }

        let previousActive = activeTVID
        if var source = endpoints[plan.sourceTVID] {
            source.playbackSummary = source.playbackSummary.redactedForPrivateClear()
            endpoints[plan.sourceTVID] = source
        }

        target.lastHeartbeat = now
        target.activeControllerID = plan.controllerID
        target.playbackSummary = TVPlaybackSummary(
            phase: plan.wasPlaying ? .playing : .paused,
            title: plan.media.title,
            safeURLDisplay: plan.media.safeDescription,
            positionSeconds: plan.resumePositionSeconds,
            durationSeconds: target.playbackSummary.durationSeconds,
            isPrivate: false,
            queueCount: max(1, target.playbackSummary.queueCount),
            isMuted: target.playbackSummary.isMuted
        )
        endpoints[plan.targetTVID] = target
        activeTVID = plan.targetTVID

        if previousActive != plan.targetTVID {
            appendEvent(.activeTVChanged(from: previousActive, to: plan.targetTVID))
        }
        handoffPhase = .completed(plan)
        appendEvent(.handoffPhaseChanged(handoffPhase))
        return handoffPhase
    }

    /// Marks the current handoff as failed while leaving the source TV undisturbed.
    @discardableResult
    public mutating func failHandoff(with error: MultiTVError) -> HandoffPhase {
        handoffPhase = .failed(plan: handoffPhase.plan, error: error)
        appendEvent(.handoffPhaseChanged(handoffPhase))
        return handoffPhase
    }

    /// Resets a finished, failed, or cancelled handoff back to `idle`.
    public mutating func resetHandoff() {
        guard handoffPhase != .idle else { return }
        handoffPhase = .idle
        appendEvent(.handoffPhaseChanged(.idle))
    }

    // MARK: - Room-Group Fan-Out

    /// Plans and projects an explicit control fan-out (`pauseAll`, `muteAll`, `stopAll`)
    /// across paired, reachable, non-conflicting TVs in `room` (or all rooms when `room == nil`).
    @discardableResult
    public mutating func planRoomFanOut(
        _ command: RoomFanOutCommand,
        room: String? = nil,
        controllerID: ControllerID,
        forceTakeover: Bool = false,
        at now: Date = Date()
    ) -> RoomFanOutPlan {
        let normalizedRoom = room?.trimmingCharacters(in: .whitespacesAndNewlines)
        let filterRoom = (normalizedRoom?.isEmpty == false) ? normalizedRoom : nil

        var targetIDs: [String] = []
        var skippedStaleIDs: [String] = []
        var skippedConflictedIDs: [String] = []
        var clearedPrivateIDs: [String] = []

        for record in orderedEndpoints {
            if let filterRoom {
                guard let endpointRoom = record.room,
                      endpointRoom.caseInsensitiveCompare(filterRoom) == .orderedSame else {
                    continue
                }
            }

            if !record.isPaired || record.isStale(at: now, threshold: staleThreshold) {
                skippedStaleIDs.append(record.id)
                continue
            }

            if let activeController = record.activeControllerID,
               activeController != controllerID,
               !forceTakeover {
                skippedConflictedIDs.append(record.id)
                continue
            }

            targetIDs.append(record.id)

            var updated = record
            switch command {
            case .pauseAll:
                if updated.playbackSummary.phase == .playing {
                    updated.playbackSummary = TVPlaybackSummary(
                        phase: .paused,
                        title: updated.playbackSummary.title,
                        safeURLDisplay: updated.playbackSummary.safeURLDisplay,
                        positionSeconds: updated.playbackSummary.positionSeconds,
                        durationSeconds: updated.playbackSummary.durationSeconds,
                        isPrivate: updated.playbackSummary.isPrivate,
                        queueCount: updated.playbackSummary.queueCount,
                        isMuted: updated.playbackSummary.isMuted
                    )
                }
            case .muteAll:
                updated.playbackSummary = TVPlaybackSummary(
                    phase: updated.playbackSummary.phase,
                    title: updated.playbackSummary.title,
                    safeURLDisplay: updated.playbackSummary.safeURLDisplay,
                    positionSeconds: updated.playbackSummary.positionSeconds,
                    durationSeconds: updated.playbackSummary.durationSeconds,
                    isPrivate: updated.playbackSummary.isPrivate,
                    queueCount: updated.playbackSummary.queueCount,
                    isMuted: true
                )
            case .stopAll:
                if updated.playbackSummary.isPrivate {
                    clearedPrivateIDs.append(record.id)
                    appendEvent(.privateMediaCleared(tvID: record.id))
                }
                updated.playbackSummary = updated.playbackSummary.redactedForPrivateClear()
            }
            endpoints[record.id] = updated
        }

        let plan = RoomFanOutPlan(
            command: command,
            room: filterRoom,
            targetTVIDs: targetIDs,
            skippedStaleTVIDs: skippedStaleIDs,
            skippedConflictedTVIDs: skippedConflictedIDs,
            clearedPrivateTVIDs: clearedPrivateIDs
        )
        appendEvent(.roomFanOutPlanned(plan))
        return plan
    }

    // MARK: - Helpers

    private mutating func appendEvent(_ event: MultiTVEvent) {
        recentEvents.append(event)
        if recentEvents.count > Self.maxEventLogEntries {
            recentEvents.removeFirst(recentEvents.count - Self.maxEventLogEntries)
        }
    }
}
