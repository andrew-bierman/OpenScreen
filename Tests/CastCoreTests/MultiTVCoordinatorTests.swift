import Foundation
import Testing
@testable import CastCore

@Suite("MultiTVCoordinator and TVHandoffState")
struct MultiTVCoordinatorTests {

    private let phoneA = ControllerID("phone-a")
    private let phoneB = ControllerID("phone-b")
    private let baseTime = Date(timeIntervalSince1970: 1_800_000_000)

    private func makePublicCandidate(
        url: String = "https://cdn.example.com/movie.m3u8?token=secret-token-123",
        kind: MediaKind = .hls,
        title: String = "Feature Film"
    ) throws -> MediaCandidate {
        try MediaCandidate(
            url: URL(string: url)!,
            pageURL: URL(string: "https://watch.example.com/movie")!,
            title: title,
            kind: kind,
            isPrivate: false
        )
    }

    private func makePrivateCandidate() throws -> MediaCandidate {
        try MediaCandidate(
            url: URL(string: "https://cdn.example.com/private.mp4?token=private-secret")!,
            pageURL: URL(string: "https://watch.example.com/private")!,
            title: "Private Clip",
            kind: .progressive,
            isPrivate: true
        )
    }

    // MARK: - Registry, Heartbeats, and Expiry

    @Test("MultiTVCoordinator registers TVs, tracks heartbeat staleness, and evicts expired endpoints")
    func registryHeartbeatsAndExpiry() throws {
        var coordinator = MultiTVCoordinator(staleThreshold: 15, expiryThreshold: 60)
        let livingRoom = TVEndpointRecord(
            id: "tv-living",
            name: "Living Room TV",
            room: "Living Room",
            capabilities: .appleTV,
            lastHeartbeat: baseTime
        )
        let bedroom = TVEndpointRecord(
            id: "tv-bedroom",
            name: "Bedroom TV",
            room: "Bedroom",
            capabilities: .googleCast,
            lastHeartbeat: baseTime
        )

        coordinator.register(livingRoom)
        coordinator.register(bedroom)
        #expect(coordinator.orderedEndpoints.map(\.id) == ["tv-bedroom", "tv-living"])
        #expect(coordinator.rooms == ["Bedroom", "Living Room"])

        // At +20s, living room gets a fresh heartbeat while bedroom goes stale.
        let t20 = baseTime.addingTimeInterval(20)
        try coordinator.updateHeartbeat(tvID: "tv-living", at: t20)
        #expect(!coordinator.isStale(tvID: "tv-living", at: t20))
        #expect(coordinator.isStale(tvID: "tv-bedroom", at: t20))
        #expect(coordinator.onlineEndpoints(at: t20).map(\.id) == ["tv-living"])
        #expect(coordinator.staleEndpoints(at: t20).map(\.id) == ["tv-bedroom"])

        // At +65s, bedroom exceeds expiryThreshold and is evicted.
        let t65 = baseTime.addingTimeInterval(65)
        try coordinator.updateHeartbeat(tvID: "tv-living", at: t65)
        let evicted = coordinator.pruneExpired(at: t65)
        #expect(evicted == ["tv-bedroom"])
        #expect(coordinator.endpoints["tv-bedroom"] == nil)
        #expect(coordinator.endpoints["tv-living"] != nil)
    }

    // MARK: - Live Handoff Lifecycle

    @Test("Live handoff plans, validates, transitions through all phases, and switches active TV")
    func liveHandoffFullLifecycle() throws {
        let media = try makePublicCandidate()
        var coordinator = MultiTVCoordinator(
            endpoints: [
                TVEndpointRecord(
                    id: "tv-living",
                    name: "Living Room",
                    room: "Living Room",
                    capabilities: .appleTV,
                    lastHeartbeat: baseTime,
                    activeControllerID: phoneA,
                    playbackSummary: TVPlaybackSummary(
                        phase: .playing,
                        title: media.title,
                        safeURLDisplay: media.safeDescription,
                        positionSeconds: 142,
                        isPrivate: false,
                        queueCount: 2
                    )
                ),
                TVEndpointRecord(
                    id: "tv-den",
                    name: "Den TV",
                    room: "Den",
                    capabilities: .webReceiver,
                    lastHeartbeat: baseTime
                )
            ],
            activeTVID: "tv-living"
        )

        let plan = try coordinator.planHandoff(
            from: "tv-living",
            to: "tv-den",
            media: media,
            resumePositionSeconds: 142.5,
            wasPlaying: true,
            controllerID: phoneA,
            at: baseTime
        )
        // Verify URL token redaction on HandoffPlan description.
        #expect(!plan.description.contains("secret-token-123"))
        #expect(plan.description.contains("https://cdn.example.com"))

        try coordinator.beginHandoff(plan, at: baseTime)
        #expect(coordinator.handoffPhase == .preparing(plan))
        #expect(coordinator.handoffPhase.isInProgress)

        // Cannot start a second handoff while one is in progress.
        #expect(throws: MultiTVError.handoffAlreadyInProgress) {
            _ = try coordinator.planHandoff(
                from: "tv-living",
                to: "tv-den",
                media: media,
                resumePositionSeconds: 150,
                wasPlaying: true,
                controllerID: phoneA,
                at: baseTime
            )
        }

        // Cannot skip directly from preparing to verifying.
        #expect(throws: MultiTVError.invalidHandoffTransition(current: "preparing", attempted: "verifying")) {
            try coordinator.advanceHandoffToVerifying()
        }

        try coordinator.advanceHandoffToTransferring()
        #expect(coordinator.handoffPhase == .transferring(plan))

        try coordinator.advanceHandoffToVerifying()
        #expect(coordinator.handoffPhase == .verifying(plan))

        let completedAt = baseTime.addingTimeInterval(2)
        try coordinator.completeHandoff(at: completedAt)
        #expect(coordinator.handoffPhase == .completed(plan))
        #expect(coordinator.activeTVID == "tv-den")
        #expect(coordinator.endpoints["tv-living"]?.playbackSummary.phase == .idle)
        #expect(coordinator.endpoints["tv-den"]?.playbackSummary.phase == .playing)
        #expect(coordinator.endpoints["tv-den"]?.playbackSummary.positionSeconds == 142.5)
        #expect(coordinator.endpoints["tv-den"]?.activeControllerID == phoneA)
    }

    // MARK: - Privacy Isolation & Cleanup

    @Test("Private media is blocked from handoff and scrubbed when switching away from or revoking a TV")
    func privateMediaIsolationAndCleanup() throws {
        let privateMedia = try makePrivateCandidate()
        var coordinator = MultiTVCoordinator(
            endpoints: [
                TVEndpointRecord(
                    id: "tv-private",
                    name: "Bedroom TV",
                    room: "Bedroom",
                    capabilities: .appleTV,
                    lastHeartbeat: baseTime,
                    activeControllerID: phoneA,
                    playbackSummary: TVPlaybackSummary(
                        phase: .playing,
                        title: "Private Clip",
                        safeURLDisplay: "https://cdn.example.com",
                        positionSeconds: 45,
                        isPrivate: true,
                        queueCount: 1
                    )
                ),
                TVEndpointRecord(
                    id: "tv-living",
                    name: "Living Room TV",
                    room: "Living Room",
                    capabilities: .appleTV,
                    lastHeartbeat: baseTime
                )
            ],
            activeTVID: "tv-private"
        )

        // Private metadata is redacted in string descriptions.
        let desc = coordinator.endpoints["tv-private"]!.description
        #expect(!desc.contains("Private Clip"))
        #expect(desc.contains("<private>"))

        // Handoff rejects private media.
        #expect(throws: MultiTVError.privateMediaBlocked) {
            _ = try coordinator.planHandoff(
                from: "tv-private",
                to: "tv-living",
                media: privateMedia,
                resumePositionSeconds: 45,
                wasPlaying: true,
                controllerID: phoneA,
                at: baseTime
            )
        }

        // Switching away scrubs private metadata on the previous TV.
        let switchEvents = try coordinator.selectActiveTV("tv-living", controllerID: phoneA, at: baseTime)
        #expect(switchEvents.contains(.privateMediaCleared(tvID: "tv-private")))
        #expect(coordinator.endpoints["tv-private"]?.playbackSummary.isPrivate == false)
        #expect(coordinator.endpoints["tv-private"]?.playbackSummary.title == nil)
        #expect(coordinator.endpoints["tv-private"]?.playbackSummary.phase == .idle)

        // Revoking a TV with active private playback emits privateMediaCleared and clears activeTVID.
        try coordinator.updateHeartbeat(
            tvID: "tv-living",
            at: baseTime,
            playbackSummary: TVPlaybackSummary(phase: .playing, title: "Secret", isPrivate: true, queueCount: 1)
        )
        let revokeEvents = coordinator.revoke(tvID: "tv-living")
        #expect(revokeEvents.contains(.privateMediaCleared(tvID: "tv-living")))
        #expect(revokeEvents.contains(.revokedTV(tvID: "tv-living")))
        #expect(coordinator.activeTVID == nil)
        #expect(coordinator.endpoints["tv-living"] == nil)
    }

    // MARK: - Controller Conflicts & Capabilities

    @Test("Target-TV controller conflicts and unsupported media formats are rejected unless explicitly overridden")
    func controllerConflictAndCapabilityGuards() throws {
        let hlsMedia = try makePublicCandidate(kind: .hls)
        let dashMedia = try makePublicCandidate(url: "https://cdn.example.com/stream.mpd", kind: .dash)

        var coordinator = MultiTVCoordinator(
            endpoints: [
                TVEndpointRecord(
                    id: "tv-source",
                    name: "Kitchen TV",
                    capabilities: .googleCast,
                    lastHeartbeat: baseTime,
                    activeControllerID: phoneA
                ),
                TVEndpointRecord(
                    id: "tv-owned",
                    name: "Living Room Apple TV",
                    capabilities: .appleTV,
                    lastHeartbeat: baseTime,
                    activeControllerID: phoneB
                )
            ],
            activeTVID: "tv-source"
        )

        // Selecting a TV owned by phoneB fails for phoneA without forceTakeover.
        #expect(throws: MultiTVError.controllerConflict(tvID: "tv-owned", activeController: phoneB, requestingController: phoneA)) {
            _ = try coordinator.selectActiveTV("tv-owned", controllerID: phoneA, at: baseTime)
        }

        // Handoff also rejects controller conflict.
        #expect(throws: MultiTVError.controllerConflict(tvID: "tv-owned", activeController: phoneB, requestingController: phoneA)) {
            _ = try coordinator.planHandoff(
                from: "tv-source",
                to: "tv-owned",
                media: hlsMedia,
                resumePositionSeconds: 10,
                wasPlaying: true,
                controllerID: phoneA,
                at: baseTime
            )
        }

        // Explicit forceTakeover succeeds for supported HLS media.
        let takeoverPlan = try coordinator.planHandoff(
            from: "tv-source",
            to: "tv-owned",
            media: hlsMedia,
            resumePositionSeconds: 10,
            wasPlaying: true,
            controllerID: phoneA,
            forceTakeover: true,
            at: baseTime
        )
        #expect(takeoverPlan.targetTVID == "tv-owned")

        // Apple TV target rejects unsupported DASH media even with forceTakeover.
        #expect(throws: MultiTVError.capabilityUnsupported(targetTVID: "tv-owned", kind: .dash)) {
            _ = try coordinator.planHandoff(
                from: "tv-source",
                to: "tv-owned",
                media: dashMedia,
                resumePositionSeconds: 10,
                wasPlaying: true,
                controllerID: phoneA,
                forceTakeover: true,
                at: baseTime
            )
        }
    }

    // MARK: - Room-Group Fan-Out

    @Test("Room-group fan-out targets eligible room TVs, skips stale and conflicted endpoints, and scrubs private state on stopAll")
    func roomGroupFanOut() {
        var coordinator = MultiTVCoordinator(
            staleThreshold: 15,
            endpoints: [
                TVEndpointRecord(
                    id: "tv-lr-1",
                    name: "Main TV",
                    room: "Living Room",
                    lastHeartbeat: baseTime,
                    activeControllerID: phoneA,
                    playbackSummary: TVPlaybackSummary(phase: .playing, title: "Game", isPrivate: false, queueCount: 1)
                ),
                TVEndpointRecord(
                    id: "tv-lr-2",
                    name: "Corner TV",
                    room: "Living Room",
                    lastHeartbeat: baseTime,
                    activeControllerID: nil,
                    playbackSummary: TVPlaybackSummary(phase: .playing, title: "Private", isPrivate: true, queueCount: 1)
                ),
                TVEndpointRecord(
                    id: "tv-lr-stale",
                    name: "Patio TV",
                    room: "Living Room",
                    lastHeartbeat: baseTime.addingTimeInterval(-30)
                ),
                TVEndpointRecord(
                    id: "tv-lr-conflict",
                    name: "Bar TV",
                    room: "Living Room",
                    lastHeartbeat: baseTime,
                    activeControllerID: phoneB
                ),
                TVEndpointRecord(
                    id: "tv-bed",
                    name: "Bedroom TV",
                    room: "Bedroom",
                    lastHeartbeat: baseTime,
                    activeControllerID: phoneA,
                    playbackSummary: TVPlaybackSummary(phase: .playing, title: "Show", isPrivate: false, queueCount: 1)
                )
            ]
        )

        let pausePlan = coordinator.planRoomFanOut(.pauseAll, room: "living room", controllerID: phoneA, at: baseTime)
        #expect(pausePlan.targetTVIDs == ["tv-lr-2", "tv-lr-1"])
        #expect(pausePlan.skippedStaleTVIDs == ["tv-lr-stale"])
        #expect(pausePlan.skippedConflictedTVIDs == ["tv-lr-conflict"])
        #expect(coordinator.endpoints["tv-lr-1"]?.playbackSummary.phase == .paused)
        #expect(coordinator.endpoints["tv-bed"]?.playbackSummary.phase == .playing)

        let mutePlan = coordinator.planRoomFanOut(.muteAll, room: nil, controllerID: phoneA, at: baseTime)
        #expect(mutePlan.targetTVIDs == ["tv-bed", "tv-lr-2", "tv-lr-1"])
        #expect(coordinator.endpoints["tv-bed"]?.playbackSummary.isMuted == true)

        let stopPlan = coordinator.planRoomFanOut(.stopAll, room: "Living Room", controllerID: phoneA, at: baseTime)
        #expect(stopPlan.clearedPrivateTVIDs == ["tv-lr-2"])
        #expect(coordinator.endpoints["tv-lr-2"]?.playbackSummary.isPrivate == false)
        #expect(coordinator.endpoints["tv-lr-2"]?.playbackSummary.phase == .idle)
    }
}
