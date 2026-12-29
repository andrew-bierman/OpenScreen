import Foundation
import Testing
@testable import CastCore

@Test func sessionIdentityAndMonotonicRevisions() throws {
    let sessionA = SessionID("session-a")
    let sessionB = SessionID("session-b")
    let controller = ControllerID("iphone-1")
    let url = URL(string: "https://example.org/stream.m3u8")!

    var authority = ReceiverSessionAuthority(sessionID: sessionA)
    #expect(authority.revision == .initial)

    // Wrong session ID is rejected without advancing revision.
    let mismatch = authority.apply(
        SessionCommandEnvelope(sessionID: sessionB, controllerID: controller, command: .load(url, title: "Film"))
    )
    #expect(mismatch.outcome == .rejected(.sessionMismatch(expected: sessionA, received: sessionB)))
    #expect(authority.revision == .initial)

    // Invalid commands and empty/oversized IDs are rejected without claiming ownership or advancing revision.
    let invalidCommand = authority.apply(
        SessionCommandEnvelope(sessionID: sessionA, controllerID: controller, command: .seek(.infinity))
    )
    #expect(invalidCommand.outcome == .rejected(.invalidCommand))
    #expect(authority.revision == .initial)
    #expect(authority.activeControllerID == nil)

    let emptyController = authority.apply(
        SessionCommandEnvelope(sessionID: sessionA, controllerID: ControllerID(""), command: .load(url, title: "Film"))
    )
    #expect(emptyController.outcome == .rejected(.invalidCommand))
    #expect(authority.revision == .initial)

    // Read-only status does not claim ownership or increment revision.
    let status = authority.readStatus()
    #expect(status.outcome == .applied)
    #expect(status.snapshot.revision == .initial)
    #expect(status.snapshot.activeControllerID == nil)

    // Valid load advances revision to r1 and claims ownership.
    let loadResponse = authority.apply(
        SessionCommandEnvelope(sessionID: sessionA, expectedRevision: .initial, controllerID: controller, command: .load(url, title: "Film"))
    )
    #expect(loadResponse.outcome == .applied)
    #expect(loadResponse.snapshot.revision == SessionRevision(1))
    #expect(loadResponse.snapshot.activeControllerID == controller)
    #expect(loadResponse.snapshot.queue.current?.title == "Film")
    #expect(loadResponse.snapshot.queue.phase == .loading)

    // Subsequent mutations increment revision monotonically.
    let playResponse = authority.apply(
        SessionCommandEnvelope(sessionID: sessionA, expectedRevision: SessionRevision(1), controllerID: controller, command: .play)
    )
    #expect(playResponse.outcome == .applied)
    #expect(playResponse.snapshot.revision == SessionRevision(2))
    #expect(playResponse.snapshot.queue.phase == .playing)
}

@Test func operationIDDeduplicationIsIdempotentAndBounded() throws {
    let sessionID = SessionID("session-dedup")
    let controller = ControllerID("ipad-1")
    let urlA = URL(string: "https://example.org/a.mp4")!
    let urlB = URL(string: "https://example.org/b.mp4")!

    var authority = ReceiverSessionAuthority(sessionID: sessionID, maxRecordedOperations: 3)

    let op1 = OperationID("op-1")
    let first = authority.apply(
        SessionCommandEnvelope(sessionID: sessionID, expectedRevision: .initial, operationID: op1, controllerID: controller, command: .load(urlA, title: "A"))
    )
    #expect(first.outcome == .applied)
    #expect(first.snapshot.revision == SessionRevision(1))

    // Enqueue B so queue has [A, B].
    let op2 = OperationID("op-2")
    let second = authority.apply(
        SessionCommandEnvelope(sessionID: sessionID, expectedRevision: SessionRevision(1), operationID: op2, controllerID: controller, command: .enqueue(urlB, title: "B"))
    )
    #expect(second.outcome == .applied)
    #expect(second.snapshot.revision == SessionRevision(2))

    // Duplicate enqueue of B does not advance revision.
    let noopEnqueue = authority.apply(
        SessionCommandEnvelope(sessionID: sessionID, expectedRevision: SessionRevision(2), operationID: OperationID("op-2-dup-url"), controllerID: controller, command: .enqueue(urlB, title: "B"))
    )
    #expect(noopEnqueue.outcome == .applied)
    #expect(noopEnqueue.snapshot.revision == SessionRevision(2))

    // Polling .status repeatedly must NOT evict mutating OperationIDs from the dedup window.
    for i in 0..<10 {
        let poll = authority.apply(
            SessionCommandEnvelope(sessionID: sessionID, operationID: OperationID("status-\(i)"), controllerID: controller, command: .status)
        )
        #expect(poll.outcome == .applied)
        #expect(poll.snapshot.revision == SessionRevision(2))
    }

    // Replaying op1 (even after 10 .status polls) must still be deduplicated, NOT replay .load!
    let replayOp1 = authority.apply(
        SessionCommandEnvelope(sessionID: sessionID, expectedRevision: .initial, operationID: op1, controllerID: controller, command: .load(urlA, title: "A"))
    )
    #expect(replayOp1.outcome == .duplicate)
    #expect(replayOp1.snapshot.revision == SessionRevision(2))
    #expect(authority.revision == SessionRevision(2))
    #expect(authority.queue.items.count == 2)

    // Bounded window evicts oldest operation IDs once mutating capacity is exceeded.
    _ = authority.apply(SessionCommandEnvelope(sessionID: sessionID, operationID: OperationID("op-3"), controllerID: controller, command: .play))
    _ = authority.apply(SessionCommandEnvelope(sessionID: sessionID, operationID: OperationID("op-4"), controllerID: controller, command: .seek(12)))
    #expect(authority.revision == SessionRevision(4))

    // op1 was evicted from the 3-entry window, so reusing it now hits staleRevision instead of duplicate.
    let evictedReplay = authority.apply(
        SessionCommandEnvelope(sessionID: sessionID, expectedRevision: .initial, operationID: op1, controllerID: controller, command: .load(urlA, title: "A"))
    )
    #expect(evictedReplay.outcome == .rejected(.staleRevision(current: SessionRevision(4), expected: .initial)))
}

@Test func staleResponsesAreRejectedOnSender() throws {
    let sessionA = SessionID("session-a")
    let sessionOther = SessionID("session-other")
    let controller = ControllerID("sender-1")
    let url = URL(string: "https://example.org/video.mp4")!
    let baseTime = Date()

    var authority = ReceiverSessionAuthority(sessionID: sessionA, now: baseTime)
    var sender = SenderSessionReconciler(controllerID: controller)

    let r1 = authority.apply(sender.prepareCommand(.load(url, title: "Video"), sessionID: sessionA), at: baseTime.addingTimeInterval(1))
    let r2 = authority.apply(sender.prepareCommand(.play, sessionID: sessionA), at: baseTime.addingTimeInterval(2))
    let r3 = authority.apply(sender.prepareCommand(.seek(45), sessionID: sessionA), at: baseTime.addingTimeInterval(3))

    // Apply newest response first (simulating out-of-order delivery).
    #expect(sender.reconcile(r3) == .accepted(r3.snapshot))
    #expect(sender.authoritativeSnapshot?.revision == SessionRevision(3))
    #expect(sender.authoritativeSnapshot?.positionSeconds == 45)

    // Older responses r2 and r1 must be ignored without regressing state.
    #expect(sender.reconcile(r2) == .ignoredStaleRevision(current: SessionRevision(3), received: SessionRevision(2)))
    #expect(sender.reconcile(r1) == .ignoredStaleRevision(current: SessionRevision(3), received: SessionRevision(1)))
    #expect(sender.authoritativeSnapshot?.revision == SessionRevision(3))
    #expect(sender.authoritativeSnapshot?.positionSeconds == 45)
    #expect(sender.pendingOperations.isEmpty)

    // readStatus() at the same revision with a newer timestamp must be accepted as a valid refresh.
    let newerStatus = authority.readStatus(at: baseTime.addingTimeInterval(10))
    #expect(sender.reconcile(newerStatus) == .accepted(newerStatus.snapshot))

    // readStatus() at the same revision with an older timestamp must be ignored as stale.
    let olderStatus = authority.readStatus(at: baseTime.addingTimeInterval(5))
    #expect(sender.reconcile(olderStatus) == .ignoredStaleRevision(current: SessionRevision(3), received: SessionRevision(3)))

    // Response from a different session is ignored.
    let otherAuthority = ReceiverSessionAuthority(sessionID: sessionOther, initialRevision: SessionRevision(99))
    let otherStatus = otherAuthority.readStatus()
    #expect(sender.reconcile(otherStatus) == .ignoredStaleSession(expected: sessionA, received: sessionOther))
    #expect(sender.authoritativeSnapshot?.sessionID == sessionA)
}

@Test func reconnectReadsActualStatusWithoutReplayingLoads() throws {
    let sessionID = SessionID("session-reconnect")
    let controller = ControllerID("iphone-main")
    let initialURL = URL(string: "https://example.org/ep1.m3u8")!
    let pendingURL = URL(string: "https://example.org/ep2.m3u8")!

    var authority = ReceiverSessionAuthority(sessionID: sessionID)
    var sender = SenderSessionReconciler(controllerID: controller)

    let initialLoad = sender.prepareCommand(.load(initialURL, title: "Episode 1"), sessionID: sessionID)
    #expect(sender.reconcile(authority.apply(initialLoad)) == .accepted(authority.snapshot()))
    _ = sender.reconcile(authority.apply(sender.prepareCommand(.play, sessionID: sessionID)))

    // Sender queues a new .load while connection drops before delivery.
    _ = sender.prepareCommand(.load(pendingURL, title: "Episode 2"), sessionID: sessionID)
    #expect(sender.pendingOperations.count == 1)

    sender.handleDisconnect()
    authority.markDisconnected()
    #expect(sender.connectionState == .disconnected)
    #expect(sender.pendingOperations.isEmpty)
    #expect(authority.queue.phase == .disconnected)

    // Receiver continues playing Episode 1 while sender is backgrounded for a long interval (e.g. 6 hours).
    let sixHoursLater = Date().addingTimeInterval(6 * 3600)
    _ = authority.apply(
        SessionCommandEnvelope(sessionID: sessionID, controllerID: controller, command: .play),
        at: sixHoursLater
    )
    _ = authority.apply(
        SessionCommandEnvelope(sessionID: sessionID, controllerID: controller, command: .seek(1840)),
        at: sixHoursLater
    )

    // Reconnect must emit .status, never replay .load.
    let reconnectEnvelope = sender.beginReconnect(sessionID: sessionID)
    #expect(reconnectEnvelope.command == .status)
    #expect(sender.connectionState == .reconnecting)
    #expect(sender.pendingOperations.isEmpty)

    let statusResponse = authority.apply(reconnectEnvelope, at: sixHoursLater)
    let result = sender.reconcile(statusResponse)
    #expect(result == .accepted(statusResponse.snapshot))
    #expect(sender.connectionState == .connected)
    #expect(sender.authoritativeSnapshot?.queue.current?.title == "Episode 1")
    #expect(sender.authoritativeSnapshot?.queue.phase == .playing)
    #expect(sender.authoritativeSnapshot?.positionSeconds == 1840)

    // adoptSession clears pending operations from older sessions.
    let newSession = ReceiverSessionAuthority(sessionID: SessionID("session-new")).snapshot()
    _ = sender.prepareCommand(.play, sessionID: sessionID)
    sender.adoptSession(newSession)
    #expect(sender.authoritativeSnapshot?.sessionID == newSession.sessionID)
    #expect(sender.pendingOperations.isEmpty)
}

@Test func multiControllerConflictAndTakeoverSemantics() throws {
    let sessionID = SessionID("session-shared")
    let controllerA = ControllerID("controller-a")
    let controllerB = ControllerID("controller-b")
    let url = URL(string: "https://example.org/movie.m3u8")!

    var authority = ReceiverSessionAuthority(sessionID: sessionID)
    var senderA = SenderSessionReconciler(controllerID: controllerA)
    var senderB = SenderSessionReconciler(controllerID: controllerB)

    // Controller A loads and claims the session with shared OperationID "shared-op".
    let sharedOp = OperationID("shared-op")
    let loadA = authority.apply(senderA.prepareCommand(.load(url, title: "Movie"), sessionID: sessionID, operationID: sharedOp))
    #expect(senderA.reconcile(loadA) == .accepted(loadA.snapshot))
    #expect(authority.activeControllerID == controllerA)

    // Controller B reusing the same OperationID must still hit controllerConflict, never .duplicate.
    let collisionB = authority.apply(senderB.prepareCommand(.pause, sessionID: sessionID, operationID: sharedOp))
    #expect(collisionB.outcome == .rejected(.controllerConflict(activeController: controllerA, requestingController: controllerB)))

    // Controller B can read status without conflict.
    let statusB = authority.apply(senderB.prepareCommand(.status, sessionID: sessionID))
    #expect(senderB.reconcile(statusB) == .accepted(statusB.snapshot))

    // Controller B attempting to pause is rejected with controllerConflict; queue & revision stay untouched.
    let pauseB = authority.apply(senderB.prepareCommand(.pause, sessionID: sessionID))
    #expect(pauseB.outcome == .rejected(.controllerConflict(activeController: controllerA, requestingController: controllerB)))
    #expect(authority.revision == SessionRevision(1))
    if case .conflict(let active, _) = senderB.reconcile(pauseB) {
        #expect(active == controllerA)
    } else {
        Issue.record("Expected conflict reconciliation result for controller B")
    }

    // Controller B explicitly takes over the session.
    let takeoverResponse = authority.takeover(by: controllerB, sessionID: sessionID, operationID: OperationID("takeover-b"))
    #expect(takeoverResponse.outcome == .applied)
    #expect(takeoverResponse.snapshot.activeControllerID == controllerB)
    #expect(takeoverResponse.snapshot.revision == SessionRevision(2))
    #expect(senderB.reconcile(takeoverResponse) == .accepted(takeoverResponse.snapshot))

    // Controller A is now locked out and sees controllerConflict.
    let seekA = authority.apply(senderA.prepareCommand(.seek(30), sessionID: sessionID))
    #expect(seekA.outcome == .rejected(.controllerConflict(activeController: controllerB, requestingController: controllerA)))
    if case .conflict(let active, _) = senderA.reconcile(seekA) {
        #expect(active == controllerB)
    } else {
        Issue.record("Expected conflict for displaced controller A")
    }
}

@Test func stressOutOfOrderStaleResponsesAndLongBackgroundIntervals() throws {
    let sessionID = SessionID("session-stress")
    let controllerA = ControllerID("controller-a")
    let controllerB = ControllerID("controller-b")
    let url = URL(string: "https://example.org/live.m3u8")!

    var authority = ReceiverSessionAuthority(sessionID: sessionID, maxRecordedOperations: 64)
    var senderA = SenderSessionReconciler(controllerID: controllerA)
    var senderB = SenderSessionReconciler(controllerID: controllerB)

    let start = Date()
    _ = senderA.reconcile(authority.apply(senderA.prepareCommand(.load(url, title: "Live"), sessionID: sessionID), at: start))

    var capturedResponses: [SessionResponse] = []
    for step in 1...120 {
        let timestamp = start.addingTimeInterval(Double(step) * 300)
        if step % 30 == 0 {
            // Periodic controller handoff across long background intervals.
            let nextController = (step / 30).isMultiple(of: 2) ? controllerA : controllerB
            let takeover = authority.takeover(by: nextController, sessionID: sessionID, at: timestamp)
            capturedResponses.append(takeover)
            if nextController == controllerA {
                _ = senderA.reconcile(takeover)
            } else {
                _ = senderB.reconcile(takeover)
            }
        } else {
            let activeIsA = authority.activeControllerID == controllerA
            let env = activeIsA
                ? senderA.prepareCommand(.seek(Double(step * 10)), sessionID: sessionID)
                : senderB.prepareCommand(.seek(Double(step * 10)), sessionID: sessionID)
            let resp = authority.apply(env, at: timestamp)
            capturedResponses.append(resp)
            if activeIsA {
                _ = senderA.reconcile(resp)
            } else {
                _ = senderB.reconcile(resp)
            }
        }
    }

    let finalSnapshot = authority.snapshot(at: start.addingTimeInterval(120 * 300))
    #expect(finalSnapshot.revision == SessionRevision(121))

    // Replay all historical responses in reverse order against a reconciler at the final revision;
    // every single older response must be rejected as stale.
    var observer = SenderSessionReconciler(controllerID: controllerA, authoritativeSnapshot: finalSnapshot)
    for stale in capturedResponses.reversed().dropFirst() {
        let result = observer.reconcile(stale)
        #expect(result == .ignoredStaleRevision(current: finalSnapshot.revision, received: stale.snapshot.revision))
    }
    #expect(observer.authoritativeSnapshot?.revision == finalSnapshot.revision)
}

@Test func rejectedFirstCommandDoesNotClaimOwnership() throws {
    let sessionID = SessionID("session-full")
    let url = URL(string: "https://example.org/a.mp4")!
    var queue = PlaybackQueue()
    queue.enqueue(try MediaCandidate(url: url, pageURL: url, title: "A"))
    var authority = ReceiverSessionAuthority(sessionID: sessionID, queue: queue, maxQueueItems: 1)

    let rejected = authority.apply(SessionCommandEnvelope(
        sessionID: sessionID, controllerID: ControllerID("a"),
        command: .enqueue(URL(string: "https://example.org/b.mp4")!, title: "B")
    ))
    #expect(rejected.outcome == .rejected(.invalidCommand))
    #expect(authority.activeControllerID == nil)

    let accepted = authority.apply(SessionCommandEnvelope(sessionID: sessionID, controllerID: ControllerID("b"), command: .play))
    #expect(accepted.outcome == .applied)
    #expect(authority.activeControllerID == ControllerID("b"))
}

@Test func retryAfterTakeoverReportsCurrentOwner() throws {
    let sessionID = SessionID("session-retry")
    let first = ControllerID("a")
    let second = ControllerID("b")
    let url = URL(string: "https://example.org/a.mp4")!
    var authority = ReceiverSessionAuthority(sessionID: sessionID)
    var sender = SenderSessionReconciler(controllerID: first)
    _ = sender.reconcile(authority.apply(sender.prepareCommand(.load(url, title: "A"), sessionID: sessionID)))

    // The response to this command is lost, and another controller takes over before the retry.
    let lost = sender.prepareCommand(.pause, sessionID: sessionID)
    _ = authority.apply(lost)
    _ = authority.takeover(by: second, sessionID: sessionID)
    let retry = authority.apply(lost)
    #expect(retry.outcome == .duplicate)
    _ = sender.reconcile(retry)
    #expect(sender.authoritativeSnapshot?.activeControllerID == second)
    #expect(sender.pendingOperations.isEmpty)
}

@Test func reconnectToRestartedReceiverReportsReplacementSession() throws {
    let oldID = SessionID("before-restart")
    var sender = SenderSessionReconciler(authoritativeSnapshot: ReceiverSessionAuthority(sessionID: oldID).snapshot())
    var restarted = ReceiverSessionAuthority(sessionID: SessionID("after-restart"))

    let response = restarted.apply(sender.beginReconnect(sessionID: oldID))
    guard case .rejected(.sessionMismatch, let replacement) = sender.reconcile(response) else {
        Issue.record("Expected the replacement session to be reported")
        return
    }
    sender.adoptSession(replacement)
    #expect(sender.connectionState == .connected)
    #expect(sender.authoritativeSnapshot?.sessionID == restarted.sessionID)
}

@Test func privacySubtitlesAndOwnershipReleaseWorkThroughAuthority() throws {
    let sessionID = SessionID("session-privacy-subtitles")
    let controllerA = ControllerID("tls-a")
    let controllerB = ControllerID("tls-b")
    let videoURL = URL(string: "https://example.org/private.m3u8")!
    let subURL = URL(string: "https://cdn.example.org/sub.vtt?token=secret")!
    let subtitle = ReceiverSubtitle(url: subURL, language: "en", label: "English", format: "vtt")

    var authority = ReceiverSessionAuthority(sessionID: sessionID)
    let loadPrivate = authority.apply(
        SessionCommandEnvelope(
            sessionID: sessionID,
            controllerID: controllerA,
            command: .load(videoURL, title: "Private Film", isPrivate: true, subtitles: [subtitle])
        )
    )
    #expect(loadPrivate.outcome == .applied)
    #expect(authority.queue.current?.isPrivate == true)
    #expect(authority.queue.current?.subtitles.count == 1)
    #expect(authority.queue.current?.subtitles.first?.url == subURL)
    #expect(!subtitle.description.contains("secret"))

    // Another controller is blocked until ownership is released.
    let blockedB = authority.apply(
        SessionCommandEnvelope(sessionID: sessionID, controllerID: controllerB, command: .pause)
    )
    #expect(blockedB.outcome == .rejected(.controllerConflict(activeController: controllerA, requestingController: controllerB)))

    // Releasing ownership and clearing private items lets controller B claim cleanly without seeing private media.
    authority.releaseOwnership(ifHeldBy: controllerA)
    authority.removePrivateItems()
    #expect(authority.activeControllerID == nil)
    #expect(authority.queue.items.isEmpty)

    let claimB = authority.apply(
        SessionCommandEnvelope(
            sessionID: sessionID,
            controllerID: controllerB,
            command: .enqueue(URL(string: "https://example.org/public.mp4")!, title: "Public")
        )
    )
    #expect(claimB.outcome == .applied)
    #expect(authority.activeControllerID == controllerB)
}

@Test func nextKeepsEarlierItemsAndRemoveCurrentDropsThePlayingOne() throws {
    let sessionID = SessionID("session-cursor")
    let controller = ControllerID("tls-phone")
    let first = try #require(URL(string: "https://example.org/first.mp4"))
    let second = try #require(URL(string: "https://example.org/second.mp4"))
    let third = try #require(URL(string: "https://example.org/third.mp4"))
    var authority = ReceiverSessionAuthority(sessionID: sessionID)

    #expect(authority.apply(SessionCommandEnvelope(sessionID: sessionID, controllerID: controller, command: .load(first, title: "First"))).outcome == .applied)
    #expect(authority.apply(SessionCommandEnvelope(sessionID: sessionID, controllerID: controller, command: .enqueue(second, title: "Second"))).outcome == .applied)
    #expect(authority.apply(SessionCommandEnvelope(sessionID: sessionID, controllerID: controller, command: .enqueue(third, title: "Third"))).outcome == .applied)

    let before = authority.revision
    let advanced = authority.apply(SessionCommandEnvelope(sessionID: sessionID, controllerID: controller, command: .next))
    #expect(advanced.outcome == .applied)
    #expect(authority.playbackIndex == 1)
    #expect(authority.queue.items.map(\.title) == ["First", "Second", "Third"])
    #expect(authority.revision > before)

    let removed = authority.apply(SessionCommandEnvelope(sessionID: sessionID, controllerID: controller, command: .removeCurrent))
    #expect(removed.outcome == .applied)
    #expect(authority.queue.items.map(\.title) == ["First", "Third"])
    #expect(authority.playbackIndex == 1)
    #expect(authority.queue.items[authority.playbackIndex].title == "Third")

    let stuck = authority.apply(SessionCommandEnvelope(sessionID: sessionID, controllerID: controller, command: .next))
    #expect(stuck.outcome == .applied)
    #expect(authority.playbackIndex == 1)
    #expect(authority.queue.items.map(\.title) == ["First", "Third"])
}

@Test func commandWithoutAPeerDoesNotClaimTheSession() throws {
    let sessionID = SessionID("session-unclaimed")
    var authority = ReceiverSessionAuthority(sessionID: sessionID)
    let loaded = authority.apply(
        SessionCommandEnvelope(
            sessionID: sessionID,
            controllerID: ControllerID("local-receiver"),
            command: .load(try #require(URL(string: "https://example.org/a.mp4")), title: "A")
        ),
        claimController: false
    )
    #expect(loaded.outcome == .applied)
    #expect(authority.activeControllerID == nil)

    let claim = authority.apply(
        SessionCommandEnvelope(sessionID: sessionID, controllerID: ControllerID("tls-phone"), command: .pause)
    )
    #expect(claim.outcome == .applied)
    #expect(authority.activeControllerID == ControllerID("tls-phone"))
}

@Test func commandsHoldUntilTheFirstSessionReply() {
    var gate = PreSessionCommandGate()
    #expect(gate.route(sessionKnown: false) == .hold)
    #expect(gate.route(sessionKnown: true) == .versioned)
    gate.noteSessionResponse()
    #expect(gate.route(sessionKnown: false) == .hold)
}

@Test func receiverThatNeverRepliesFallsBackToUnversionedAfterTheTimeout() {
    var gate = PreSessionCommandGate()
    #expect(gate.route(sessionKnown: false) == .hold)
    gate.noteReplyTimeout()
    #expect(gate.route(sessionKnown: false) == .unversioned)
    #expect(gate.route(sessionKnown: true) == .versioned)
}

@Test func aSessionReplyBeforeTheTimeoutKeepsTheReceiverVersioned() {
    var gate = PreSessionCommandGate()
    gate.noteSessionResponse()
    gate.noteReplyTimeout()
    #expect(!gate.receiverLacksSessions)
    // A late reply from a slow receiver also clears an earlier timeout.
    var slow = PreSessionCommandGate()
    slow.noteReplyTimeout()
    slow.noteSessionResponse()
    #expect(!slow.receiverLacksSessions)
    #expect(slow.route(sessionKnown: false) == .hold)
}

@Test func aFreshGateHoldsAgainAfterAReconnect() {
    var gate = PreSessionCommandGate()
    gate.noteReplyTimeout()
    gate = PreSessionCommandGate()
    #expect(gate == PreSessionCommandGate())
    #expect(gate.route(sessionKnown: false) == .hold)
}

@Test func dropNoticesAreSpecific() {
    let a = SessionID("a"), b = SessionID("b")
    let messages = [
        CommandDropNotice.message(for: .sessionMismatch(expected: a, received: b)),
        CommandDropNotice.message(for: .invalidCommand),
        CommandDropNotice.message(for: .staleRevision(current: .initial, expected: .initial)),
        CommandDropNotice.message(for: .controllerConflict(activeController: ControllerID("x"), requestingController: ControllerID("y")))
    ]
    #expect(messages == [
        "The TV restarted. Send that again.",
        "The TV could not use that command.",
        "The TV changed before that arrived. Send that again.",
        "Another phone is controlling this TV."
    ])
}

private func makeCursorAuthority(_ items: [(name: String, isPrivate: Bool)], playing index: Int) throws -> ReceiverSessionAuthority {
    var queue = PlaybackQueue()
    for item in items {
        let url = try #require(URL(string: "https://example.org/\(item.name).mp4"))
        queue.enqueue(try MediaCandidate(url: url, pageURL: url, title: item.name, isPrivate: item.isPrivate))
    }
    var authority = ReceiverSessionAuthority(sessionID: SessionID("session-cursor"), queue: queue)
    authority.selectPlaybackIndex(index)
    _ = authority.apply(SessionCommandEnvelope(sessionID: authority.sessionID, controllerID: ControllerID("phone"), command: .seek(30)))
    return authority
}

@discardableResult
private func send(_ command: ReceiverCommand, to authority: inout ReceiverSessionAuthority, as controller: String = "phone",
                  expecting revision: SessionRevision? = nil) -> SessionResponseOutcome {
    authority.apply(SessionCommandEnvelope(
        sessionID: authority.sessionID, expectedRevision: revision, controllerID: ControllerID(controller), command: command)).outcome
}

@Test func jumpingBackKeepsTheQueueAndRemovingAnotherItemKeepsPlayback() throws {
    var authority = try makeCursorAuthority([("a", false), ("b", false), ("c", false)], playing: 2)
    let ids = try (0..<3).map { try #require(authority.itemID(at: $0)) }
    #expect(Set(ids).count == 3)

    #expect(send(.playItem(ids[0]), to: &authority) == .applied)
    #expect(authority.playbackIndex == 0)
    #expect(authority.positionSeconds == 0)
    #expect(authority.queue.items.map(\.title) == ["a", "b", "c"])

    send(.seek(12), to: &authority)
    #expect(send(.removeItem(ids[1]), to: &authority) == .applied)
    #expect(authority.queue.items.map(\.title) == ["a", "c"])
    #expect(authority.currentItemID == ids[0])
    #expect(authority.positionSeconds == 12)

    // Removing an earlier item moves the index but not the video.
    send(.playItem(ids[2]), to: &authority)
    send(.seek(7), to: &authority)
    send(.removeItem(ids[0]), to: &authority)
    #expect(authority.playbackIndex == 0)
    #expect(authority.currentItemID == ids[2])
    #expect(authority.positionSeconds == 7)

    send(.removeItem(ids[2]), to: &authority)
    #expect(authority.queue.items.isEmpty)
    #expect(authority.currentItemID == nil)
}

@Test func jumpToTheCurrentOrAMissingItemChangesNothing() throws {
    var authority = try makeCursorAuthority([("a", false), ("b", false)], playing: 1)
    let revision = authority.revision
    let current = try #require(authority.currentItemID)
    #expect(send(.playItem(current), to: &authority) == .applied)
    #expect(send(.playItem(UUID()), to: &authority) == .applied)
    #expect(send(.removeItem(UUID()), to: &authority) == .applied)
    #expect(authority.revision == revision)
    #expect(authority.playbackIndex == 1)
    #expect(authority.positionSeconds == 30)
}

@Test func itemCommandsKeepOwnershipAndRevisionRules() throws {
    var authority = try makeCursorAuthority([("a", false), ("b", false)], playing: 0)
    let second = try #require(authority.itemID(at: 1))
    let current = authority.revision
    for command in [ReceiverCommand.playItem(second), .removeItem(second), .selectSubtitle(nil, itemID: second)] {
        #expect(send(command, to: &authority, as: "other") == .rejected(.controllerConflict(
            activeController: ControllerID("phone"), requestingController: ControllerID("other"))))
        #expect(send(command, to: &authority, expecting: .initial) == .rejected(.staleRevision(current: current, expected: .initial)))
    }
    #expect(authority.playbackIndex == 0)
    #expect(authority.queue.items.count == 2)
}

@Test func itemIDsSurviveRetryAndEndWithTheirItem() throws {
    var authority = try makeCursorAuthority([("a", false), ("b", false)], playing: 0)
    let first = try #require(authority.currentItemID)
    send(.retryCurrent, to: &authority)
    #expect(authority.currentItemID == first)
    send(.removeItem(first), to: &authority)
    let url = try #require(URL(string: "https://example.org/a.mp4"))
    send(.enqueue(url, title: "a"), to: &authority)
    #expect(authority.itemID(at: 1) != nil)
    #expect(authority.itemID(at: 1) != first)
}

@Test func loadingTheSameVideoAgainGivesItANewID() throws {
    var authority = ReceiverSessionAuthority()
    let url = try #require(URL(string: "https://example.org/a.mp4"))
    send(.load(url, title: "a"), to: &authority)
    let first = try #require(authority.currentItemID)
    send(.load(url, title: "a"), to: &authority)
    let second = try #require(authority.currentItemID)
    #expect(second != first, "A late command for the first load must not reach the second")
}

@Test func subtitleChoiceMustNameATrackOfTheCurrentItem() throws {
    var authority = ReceiverSessionAuthority()
    let url = try #require(URL(string: "https://example.org/a.mp4"))
    let tracks = try ["en", "es"].map {
        ReceiverSubtitle(url: try #require(URL(string: "https://example.org/\($0).vtt")), language: $0, label: $0)
    }
    send(.load(url, title: "a", subtitles: tracks), to: &authority)
    let first = try #require(authority.currentItemID)
    #expect(send(.selectSubtitle(1, itemID: first), to: &authority) == .applied)
    #expect(send(.selectSubtitle(nil, itemID: first), to: &authority) == .applied)
    #expect(send(.selectSubtitle(2, itemID: first), to: &authority) == .rejected(.invalidCommand))

    let next = try #require(URL(string: "https://example.org/b.mp4"))
    send(.enqueue(next, title: "b", subtitles: tracks), to: &authority)
    send(.next, to: &authority)
    #expect(authority.currentItemID != first)
    let revision = authority.revision
    #expect(send(.selectSubtitle(1, itemID: first), to: &authority) == .applied)
    #expect(authority.revision == revision, "A choice for the previous video changes nothing")
}

@Test func removingThePlayingPrivateItemContinuesWithTheNextPublicOne() throws {
    var skipping = try makeCursorAuthority([("p1", true), ("p2", true), ("a", false), ("b", false)], playing: 1)
    skipping.removePrivateItems()
    #expect(skipping.queue.items[skipping.playbackIndex].title == "a")
    #expect(skipping.positionSeconds == 0)

    var middle = try makeCursorAuthority([("a", false), ("p", true), ("b", false)], playing: 1)
    middle.removePrivateItems()
    #expect(middle.queue.items[middle.playbackIndex].title == "b")

    // Nothing follows the private item, so the cursor stays on the last one left.
    var last = try makeCursorAuthority([("a", false), ("b", false), ("p", true)], playing: 2)
    last.removePrivateItems()
    #expect(last.queue.items[last.playbackIndex].title == "b")
}

@Test func removingPrivateItemsBehindThePlayingOneKeepsItsPosition() throws {
    var authority = try makeCursorAuthority([("p", true), ("a", false), ("b", false)], playing: 1)
    let revision = authority.revision
    authority.removePrivateItems()
    #expect(authority.queue.items[authority.playbackIndex].title == "a")
    #expect(authority.positionSeconds == 30)
    #expect(authority.revision > revision)

    // With nothing private left, senders must not see a change.
    let settled = authority.revision
    authority.removePrivateItems()
    #expect(authority.revision == settled)
}

@Test func selectingAnInvalidOrCurrentIndexChangesNothing() throws {
    var authority = try makeCursorAuthority([("a", false), ("b", false)], playing: 1)
    let revision = authority.revision
    for index in [-1, 1, 2] { authority.selectPlaybackIndex(index) }
    #expect(authority.playbackIndex == 1)
    #expect(authority.positionSeconds == 30)
    #expect(authority.revision == revision)

    authority.selectPlaybackIndex(0)
    #expect(authority.playbackIndex == 0)
    #expect(authority.positionSeconds == 0)
    #expect(authority.revision == revision.next())
}

@Test func retriedNextAdvancesOnce() throws {
    var authority = try makeCursorAuthority([("a", false), ("b", false), ("c", false)], playing: 0)
    let next = SessionCommandEnvelope(sessionID: authority.sessionID, controllerID: ControllerID("phone"), command: .next)
    #expect(authority.apply(next).outcome == .applied)
    #expect(authority.apply(next).outcome == .duplicate)
    #expect(authority.playbackIndex == 1)
}

@Test func rejectedOperationCanBeRetriedWithTheCurrentRevision() throws {
    var authority = try makeCursorAuthority([("a", false), ("b", false)], playing: 0)
    let operation = OperationID("retry-me")
    func next(expecting revision: SessionRevision) -> SessionCommandEnvelope {
        SessionCommandEnvelope(sessionID: authority.sessionID, expectedRevision: revision, operationID: operation, controllerID: ControllerID("phone"), command: .next)
    }
    let current = authority.revision
    #expect(authority.apply(next(expecting: .initial)).outcome == .rejected(.staleRevision(current: current, expected: .initial)))
    // A rejection must not enter the dedup window, or the retry would be reported as already done.
    #expect(authority.apply(next(expecting: current)).outcome == .applied)
    #expect(authority.playbackIndex == 1)
}

@Test func replyFromAnotherSessionDoesNotSettlePendingCommands() throws {
    let sessionID = SessionID("session-current")
    let operation = OperationID("shared-op")
    var sender = SenderSessionReconciler(authoritativeSnapshot: ReceiverSessionAuthority(sessionID: sessionID).snapshot())
    _ = sender.prepareCommand(.pause, sessionID: sessionID, operationID: operation)

    let other = ReceiverSessionAuthority(sessionID: SessionID("session-other")).snapshot()
    _ = sender.reconcile(SessionResponse(snapshot: other, acknowledgedOperationID: operation, outcome: .applied))
    #expect(sender.pendingOperations.map(\.operationID) == [operation])
    #expect(sender.authoritativeSnapshot?.sessionID == sessionID)
}

@Test func ringBufferDeduplicationPreservesExactFIFOWindowAcrossWraparound() throws {
    let sessionID = SessionID("session-ring-fifo")
    let controller = ControllerID("iphone-ring")
    let url = try #require(URL(string: "https://example.org/ring.mp4"))
    var authority = ReceiverSessionAuthority(sessionID: sessionID, maxRecordedOperations: 4)

    _ = authority.apply(SessionCommandEnvelope(sessionID: sessionID, operationID: OperationID("op-0"), controllerID: controller, command: .load(url, title: "Ring")))
    for i in 1...10 {
        let resp = authority.apply(SessionCommandEnvelope(sessionID: sessionID, operationID: OperationID("op-\(i)"), controllerID: controller, command: .seek(Double(i * 5))))
        #expect(resp.outcome == .applied)
    }

    // Last 4 operations (op-7..op-10) must deduplicate cleanly after multiple ring wraparounds.
    for i in 7...10 {
        let dup = authority.apply(SessionCommandEnvelope(sessionID: sessionID, operationID: OperationID("op-\(i)"), controllerID: controller, command: .play))
        #expect(dup.outcome == .duplicate)
    }

    // Earlier operations (op-0..op-6) must be evicted and rejected on stale revision.
    for i in 0...6 {
        let evicted = authority.apply(SessionCommandEnvelope(sessionID: sessionID, expectedRevision: .initial, operationID: OperationID("op-\(i)"), controllerID: controller, command: .play))
        #expect(evicted.outcome == .rejected(.staleRevision(current: authority.revision, expected: .initial)))
    }
}

@Test func incrementalItemIDMapsStaySynchronizedAcrossQueueMutationsAndPhaseChanges() throws {
    var authority = ReceiverSessionAuthority(sessionID: SessionID("session-id-sync"))
    let controller = ControllerID("iphone-sync")
    let urls = try (0..<4).map { try #require(URL(string: "https://example.org/v\($0).mp4")) }

    _ = authority.apply(SessionCommandEnvelope(sessionID: authority.sessionID, controllerID: controller, command: .load(urls[0], title: "V0")))
    for i in 1..<4 {
        _ = authority.apply(SessionCommandEnvelope(sessionID: authority.sessionID, controllerID: controller, command: .enqueue(urls[i], title: "V\(i)")))
    }
    let initialIDs = try (0..<4).map { try #require(authority.itemID(at: $0)) }
    #expect(Set(initialIDs).count == 4)

    // Phase-only commands keep every item UUID stable.
    _ = authority.apply(SessionCommandEnvelope(sessionID: authority.sessionID, controllerID: controller, command: .play))
    _ = authority.apply(SessionCommandEnvelope(sessionID: authority.sessionID, controllerID: controller, command: .pause))
    _ = authority.apply(SessionCommandEnvelope(sessionID: authority.sessionID, controllerID: controller, command: .seek(42)))
    for i in 0..<4 {
        #expect(authority.itemID(at: i) == initialIDs[i])
    }

    // Removing an item invalidates its old UUID while keeping remaining items addressable.
    _ = authority.apply(SessionCommandEnvelope(sessionID: authority.sessionID, controllerID: controller, command: .removeItem(initialIDs[1])))
    #expect(authority.queue.items.count == 3)
    #expect(authority.apply(SessionCommandEnvelope(sessionID: authority.sessionID, controllerID: controller, command: .playItem(initialIDs[1]))).snapshot.revision == authority.revision)
    _ = authority.apply(SessionCommandEnvelope(sessionID: authority.sessionID, controllerID: controller, command: .playItem(initialIDs[3])))
    #expect(authority.currentItemID == initialIDs[3])

    // Re-enqueuing the removed URL produces a fresh UUID.
    _ = authority.apply(SessionCommandEnvelope(sessionID: authority.sessionID, controllerID: controller, command: .enqueue(urls[1], title: "V1-readded")))
    let readdedID = try #require(authority.itemID(at: 3))
    #expect(readdedID != initialIDs[1])
}
