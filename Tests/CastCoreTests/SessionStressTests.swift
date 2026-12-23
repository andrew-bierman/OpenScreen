import Foundation
import Testing
@testable import CastCore

@Suite("Session Reconciliation Stress")
struct SessionStressTests {
    private static let baseTime = Date(timeIntervalSince1970: 1_700_000_000)

    private func mediaURL(_ name: String) throws -> URL {
        try #require(URL(string: "https://example.org/\(name).m3u8"))
    }

    @Test func longSessionEnduranceAndBoundedMemoryCaps() throws {
        let sessionID = SessionID("stress-endurance")
        let controllers = [
            ControllerID("ctrl-0"),
            ControllerID("ctrl-1"),
            ControllerID("ctrl-2"),
        ]
        let maxRecorded = 64
        let maxQueue = 50
        let maxPending = 32

        var authority = ReceiverSessionAuthority(
            sessionID: sessionID,
            maxRecordedOperations: maxRecorded,
            maxQueueItems: maxQueue,
            now: Self.baseTime
        )
        var senders = controllers.map {
            SenderSessionReconciler(controllerID: $0, maxPendingOperations: maxPending)
        }

        // Seed initial load from controller 0.
        let seedOp = OperationID("op-seed")
        let seedEnv = senders[0].prepareCommand(
            .load(try mediaURL("seed"), title: "Seed"),
            sessionID: sessionID,
            operationID: seedOp
        )
        let seedResp = authority.apply(seedEnv, at: Self.baseTime)
        #expect(seedResp.outcome == .applied)
        #expect(senders[0].reconcile(seedResp) == .accepted(seedResp.snapshot))

        var previousRevision = authority.revision
        var recentMutatingOps: [(controllerIndex: Int, opID: OperationID, expectedRevision: SessionRevision)] = []
        var earliestMutatingOps: [(controllerIndex: Int, opID: OperationID, expectedRevision: SessionRevision)] = []

        for step in 1...600 {
            let timestamp = Self.baseTime.addingTimeInterval(Double(step) * 5)

            // Periodic controller takeover every 40 steps.
            if step.isMultiple(of: 40) {
                let nextIdx = (step / 40) % controllers.count
                let opID = OperationID("takeover-\(step)")
                let beforeRev = authority.revision
                let resp = authority.takeover(
                    by: controllers[nextIdx],
                    sessionID: sessionID,
                    operationID: opID,
                    at: timestamp
                )
                #expect(resp.outcome == .applied)
                #expect(resp.snapshot.revision > previousRevision)
                previousRevision = resp.snapshot.revision
                #expect(senders[nextIdx].reconcile(resp) == .accepted(resp.snapshot))

                let entry = (nextIdx, opID, beforeRev)
                if earliestMutatingOps.count < 10 { earliestMutatingOps.append(entry) }
                recentMutatingOps.append(entry)
                if recentMutatingOps.count > maxRecorded {
                    recentMutatingOps.removeFirst(recentMutatingOps.count - maxRecorded)
                }
                continue
            }

            // Periodic .status poll every 5 steps from a rotating controller.
            if step.isMultiple(of: 5) {
                let pollIdx = step % controllers.count
                let pollEnv = senders[pollIdx].prepareCommand(
                    .status,
                    sessionID: sessionID,
                    operationID: OperationID("poll-\(step)")
                )
                let pollResp = authority.apply(pollEnv, at: timestamp)
                #expect(pollResp.outcome == .applied)
                #expect(pollResp.snapshot.revision == previousRevision)
                #expect(senders[pollIdx].reconcile(pollResp) == .accepted(pollResp.snapshot))
            }

            let activeIdx = controllers.firstIndex(where: { $0 == authority.activeControllerID }) ?? 0

            let command: ReceiverCommand
            switch step % 7 {
            case 0:
                command = .load(try mediaURL("load-\(step)"), title: "Load \(step)")
            case 1, 2:
                if authority.queue.items.count < maxQueue {
                    command = .enqueue(try mediaURL("item-\(step)"), title: "Item \(step)")
                } else {
                    command = .removeCurrent
                }
            case 3:
                command = .play
            case 4:
                command = .pause
            case 5:
                command = .seek(Double(step * 3))
            default:
                command = authority.playbackIndex + 1 < authority.queue.items.count
                    ? .next
                    : .retryCurrent
            }

            let opID = OperationID("op-\(step)")
            let beforeRev = authority.revision
            let env = senders[activeIdx].prepareCommand(command, sessionID: sessionID, operationID: opID)
            let resp = authority.apply(env, at: timestamp)
            #expect(resp.outcome == .applied)
            #expect(resp.snapshot.revision > previousRevision)
            previousRevision = resp.snapshot.revision
            #expect(senders[activeIdx].reconcile(resp) == .accepted(resp.snapshot))

            // Queue integrity invariants at every step.
            #expect(authority.queue.items.count <= maxQueue)
            if authority.queue.items.isEmpty {
                #expect(authority.playbackIndex == 0)
            } else {
                #expect(authority.queue.items.indices.contains(authority.playbackIndex))
            }
            #expect(authority.positionSeconds.isFinite && authority.positionSeconds >= 0)

            let entry = (activeIdx, opID, beforeRev)
            if earliestMutatingOps.count < 10 { earliestMutatingOps.append(entry) }
            recentMutatingOps.append(entry)
            if recentMutatingOps.count > maxRecorded {
                recentMutatingOps.removeFirst(recentMutatingOps.count - maxRecorded)
            }
        }

        // Verify the latest maxRecorded mutating operations are still deduplicated.
        // Note: takeovers can't be re-sent as `apply` envelopes, so test all `apply` entries in recentMutatingOps
        // and verify takeovers deduplicate via `takeover(...)`.
        for (idx, opID, expectedRev) in recentMutatingOps {
            if opID.rawValue.hasPrefix("takeover-") {
                let dup = authority.takeover(by: controllers[idx], sessionID: sessionID, operationID: opID)
                #expect(dup.outcome == .duplicate)
                #expect(dup.snapshot.revision == previousRevision)
            } else {
                let dup = authority.apply(
                    SessionCommandEnvelope(
                        sessionID: sessionID,
                        expectedRevision: expectedRev,
                        operationID: opID,
                        controllerID: controllers[idx],
                        command: .play
                    )
                )
                #expect(dup.outcome == .duplicate)
                #expect(dup.snapshot.revision == previousRevision)
            }
        }

        // Verify earliest mutating operations were evicted from the bounded dedup window.
        for (idx, opID, expectedRev) in earliestMutatingOps where !opID.rawValue.hasPrefix("takeover-") {
            let evicted = authority.apply(
                SessionCommandEnvelope(
                    sessionID: sessionID,
                    expectedRevision: expectedRev,
                    operationID: opID,
                    controllerID: controllers[idx],
                    command: .play
                )
            )
            if case .rejected = evicted.outcome {
                // Expected either staleRevision or controllerConflict depending on active owner.
            } else {
                Issue.record("Expected evicted operation \(opID) to be rejected, got \(evicted.outcome)")
            }
        }

        // Verify SenderSessionReconciler.pendingOperations is strictly bounded by maxPendingOperations.
        var unackedSender = SenderSessionReconciler(controllerID: controllers[0], maxPendingOperations: maxPending)
        for i in 0..<150 {
            _ = unackedSender.prepareCommand(
                .seek(Double(i)),
                sessionID: sessionID,
                operationID: OperationID("unacked-\(i)")
            )
        }
        #expect(unackedSender.pendingOperations.count == maxPending)
        #expect(unackedSender.pendingOperations.first?.operationID == OperationID("unacked-\(150 - maxPending)"))
        #expect(unackedSender.pendingOperations.last?.operationID == OperationID("unacked-149"))
    }

    @Test func staleRevisionAndOutOfOrderResponseStorm() throws {
        let sessionID = SessionID("stress-storm")
        let otherSessionID = SessionID("stress-other-session")
        let ctrlA = ControllerID("storm-a")
        let ctrlB = ControllerID("storm-b")

        var authority = ReceiverSessionAuthority(sessionID: sessionID, now: Self.baseTime)
        var liveObserver = SenderSessionReconciler(controllerID: ctrlA)

        var staleAppliedResponses: [SessionResponse] = []
        var staleRejectedResponses: [SessionResponse] = []
        var staleConflictResponses: [SessionResponse] = []

        let loadResp = authority.apply(
            liveObserver.prepareCommand(.load(try mediaURL("storm-0"), title: "Storm 0"), sessionID: sessionID, operationID: OperationID("storm-load")),
            at: Self.baseTime.addingTimeInterval(1)
        )
        staleAppliedResponses.append(loadResp)
        #expect(liveObserver.reconcile(loadResp) == .accepted(loadResp.snapshot))

        for step in 1...180 {
            let ts = Self.baseTime.addingTimeInterval(Double(step) * 10)
            if step.isMultiple(of: 25) {
                let nextCtrl = (step / 25).isMultiple(of: 2) ? ctrlA : ctrlB
                let takeoverResp = authority.takeover(by: nextCtrl, sessionID: sessionID, operationID: OperationID("storm-takeover-\(step)"), at: ts)
                staleAppliedResponses.append(takeoverResp)
                #expect(liveObserver.reconcile(takeoverResp) == .accepted(takeoverResp.snapshot))
            } else {
                let activeIsA = authority.activeControllerID == ctrlA
                let activeCtrl = activeIsA ? ctrlA : ctrlB
                let inactiveCtrl = activeIsA ? ctrlB : ctrlA

                // Generate a genuine conflict response at this historical revision.
                let conflictResp = authority.apply(
                    SessionCommandEnvelope(sessionID: sessionID, operationID: OperationID("storm-conflict-\(step)"), controllerID: inactiveCtrl, command: .pause),
                    at: ts
                )
                #expect(conflictResp.outcome == .rejected(.controllerConflict(activeController: activeCtrl, requestingController: inactiveCtrl)))
                staleConflictResponses.append(conflictResp)

                // Generate an invalidCommand rejection at this historical revision.
                let invalidResp = authority.apply(
                    SessionCommandEnvelope(sessionID: sessionID, operationID: OperationID("storm-invalid-\(step)"), controllerID: activeCtrl, command: .seek(-5)),
                    at: ts
                )
                #expect(invalidResp.outcome == .rejected(.invalidCommand))
                staleRejectedResponses.append(invalidResp)

                // Generate a staleRevision rejection at this historical revision.
                if step > 2 {
                    let staleRevResp = authority.apply(
                        SessionCommandEnvelope(
                            sessionID: sessionID,
                            expectedRevision: SessionRevision(0),
                            operationID: OperationID("storm-stale-\(step)"),
                            controllerID: activeCtrl,
                            command: .play
                        ),
                        at: ts
                    )
                    #expect(staleRevResp.outcome == .rejected(.staleRevision(current: authority.revision, expected: SessionRevision(0))))
                    staleRejectedResponses.append(staleRevResp)
                }

                // Advance authoritative state.
                let env = SessionCommandEnvelope(
                    sessionID: sessionID,
                    expectedRevision: authority.revision,
                    operationID: OperationID("storm-seek-\(step)"),
                    controllerID: activeCtrl,
                    command: .seek(Double(step * 2))
                )
                let applied = authority.apply(env, at: ts)
                #expect(applied.outcome == .applied)
                staleAppliedResponses.append(applied)
                #expect(liveObserver.reconcile(applied) == .accepted(applied.snapshot))
            }

            // Interleave out-of-order stale applied, conflict, and rejected responses during forward progression.
            if step > 5, let ceiling = liveObserver.authoritativeSnapshot {
                let olderApplied = staleAppliedResponses[step / 3]
                if olderApplied.snapshot.revision < ceiling.revision {
                    #expect(liveObserver.reconcile(olderApplied) == .ignoredStaleRevision(current: ceiling.revision, received: olderApplied.snapshot.revision))
                }
                if let olderConflict = staleConflictResponses.first, olderConflict.snapshot.revision < ceiling.revision {
                    #expect(liveObserver.reconcile(olderConflict) == .ignoredStaleRevision(current: ceiling.revision, received: olderConflict.snapshot.revision))
                }
                if let olderRejected = staleRejectedResponses.first, olderRejected.snapshot.revision < ceiling.revision {
                    #expect(liveObserver.reconcile(olderRejected) == .ignoredStaleRevision(current: ceiling.revision, received: olderRejected.snapshot.revision))
                }
                #expect(liveObserver.authoritativeSnapshot == ceiling)
            }
        }

        // Advance one final step to create the authoritative ceiling snapshot.
        let finalTime = Self.baseTime.addingTimeInterval(5_000)
        let activeAtEnd = authority.activeControllerID ?? ctrlA
        let finalResp = authority.apply(
            SessionCommandEnvelope(
                sessionID: sessionID,
                expectedRevision: authority.revision,
                operationID: OperationID("storm-final"),
                controllerID: activeAtEnd,
                command: .play
            ),
            at: finalTime
        )
        #expect(finalResp.outcome == .applied)
        let ceilingSnapshot = finalResp.snapshot
        #expect(liveObserver.reconcile(finalResp) == .accepted(ceilingSnapshot))

        // Storm observer with interleaved out-of-order stale applied, rejected, and conflict responses.
        let stormBatch = staleAppliedResponses.reversed()
            + staleConflictResponses.reversed()
            + staleRejectedResponses
        for stale in stormBatch {
            let result = liveObserver.reconcile(stale)
            #expect(result == .ignoredStaleRevision(current: ceilingSnapshot.revision, received: stale.snapshot.revision))
            #expect(liveObserver.authoritativeSnapshot == ceilingSnapshot)
        }

        // Same-revision responses with an older timestamp (both status and conflict/rejected) must be ignored.
        let olderTimestamp = finalTime.addingTimeInterval(-1)
        let olderTimestampStatus = authority.readStatus(at: olderTimestamp)
        #expect(liveObserver.reconcile(olderTimestampStatus) == .ignoredStaleRevision(current: ceilingSnapshot.revision, received: ceilingSnapshot.revision))

        let inactiveAtEnd = activeAtEnd == ctrlA ? ctrlB : ctrlA
        let olderTimestampConflict = authority.apply(
            SessionCommandEnvelope(sessionID: sessionID, operationID: OperationID("storm-old-ts-conflict"), controllerID: inactiveAtEnd, command: .pause),
            at: olderTimestamp
        )
        #expect(liveObserver.reconcile(olderTimestampConflict) == .ignoredStaleRevision(current: ceilingSnapshot.revision, received: ceilingSnapshot.revision))

        let olderTimestampInvalid = authority.apply(
            SessionCommandEnvelope(sessionID: sessionID, operationID: OperationID("storm-old-ts-invalid"), controllerID: activeAtEnd, command: .seek(-1)),
            at: olderTimestamp
        )
        #expect(liveObserver.reconcile(olderTimestampInvalid) == .ignoredStaleRevision(current: ceilingSnapshot.revision, received: ceilingSnapshot.revision))
        #expect(liveObserver.authoritativeSnapshot == ceilingSnapshot)

        // Foreign session responses must be ignored without regressing state.
        let foreignAuthority = ReceiverSessionAuthority(
            sessionID: otherSessionID,
            initialRevision: SessionRevision(999),
            now: finalTime.addingTimeInterval(100)
        )
        #expect(liveObserver.reconcile(foreignAuthority.readStatus(at: finalTime.addingTimeInterval(100))) == .ignoredStaleSession(expected: sessionID, received: otherSessionID))
        #expect(liveObserver.authoritativeSnapshot == ceilingSnapshot)
    }

    @Test func multiControllerTakeoverChurnWithStatusPollingNeverEvictsDedup() throws {
        let sessionID = SessionID("stress-takeover-churn")
        let ctrlA = ControllerID("churn-a")
        let ctrlB = ControllerID("churn-b")
        let ctrlC = ControllerID("churn-c")
        let maxRecorded = 32

        var authority = ReceiverSessionAuthority(
            sessionID: sessionID,
            maxRecordedOperations: maxRecorded,
            now: Self.baseTime
        )

        // Record 16 mutating operations from ctrlA (half the 32-entry dedup window).
        let loadOp = OperationID("mut-load")
        #expect(authority.apply(
            SessionCommandEnvelope(sessionID: sessionID, operationID: loadOp, controllerID: ctrlA, command: .load(try mediaURL("churn"), title: "Churn")),
            at: Self.baseTime
        ).outcome == .applied)

        var recordedOps: [OperationID] = [loadOp]
        for i in 1..<16 {
            let op = OperationID("mut-\(i)")
            let resp = authority.apply(
                SessionCommandEnvelope(sessionID: sessionID, operationID: op, controllerID: ctrlA, command: .seek(Double(i * 10))),
                at: Self.baseTime.addingTimeInterval(Double(i))
            )
            #expect(resp.outcome == .applied)
            recordedOps.append(op)
        }
        let revAfterMutations = authority.revision
        #expect(revAfterMutations == SessionRevision(16))

        // Hammer with 1,000 .status polls and 60 rejected controllerConflict attempts across controllers.
        for poll in 0..<1_000 {
            let poller = [ctrlA, ctrlB, ctrlC][poll % 3]
            let pollResp = authority.apply(
                SessionCommandEnvelope(
                    sessionID: sessionID,
                    operationID: OperationID("status-poll-\(poll)"),
                    controllerID: poller,
                    command: .status
                ),
                at: Self.baseTime.addingTimeInterval(100 + Double(poll))
            )
            #expect(pollResp.outcome == .applied)
            #expect(pollResp.snapshot.revision == revAfterMutations)

            if poll < 60 {
                let intruder = poll.isMultiple(of: 2) ? ctrlB : ctrlC
                let conflictResp = authority.apply(
                    SessionCommandEnvelope(
                        sessionID: sessionID,
                        operationID: OperationID("conflict-\(poll)"),
                        controllerID: intruder,
                        command: .pause
                    )
                )
                #expect(conflictResp.outcome == .rejected(.controllerConflict(activeController: ctrlA, requestingController: intruder)))
            }
        }

        // All 16 mutating OperationIDs must still be deduplicated; .status polls must not have evicted them.
        for op in recordedOps {
            let replay = authority.apply(
                SessionCommandEnvelope(sessionID: sessionID, expectedRevision: .initial, operationID: op, controllerID: ctrlA, command: .load(try mediaURL("replay"), title: "Replay"))
            )
            #expect(replay.outcome == .duplicate)
            #expect(authority.revision == revAfterMutations)
        }

        // Another controller reusing ctrlA's OperationID must hit controllerConflict, never .duplicate.
        let crossControllerCollision = authority.apply(
            SessionCommandEnvelope(sessionID: sessionID, operationID: loadOp, controllerID: ctrlB, command: .play)
        )
        #expect(crossControllerCollision.outcome == .rejected(.controllerConflict(activeController: ctrlA, requestingController: ctrlB)))

        // Rapid takeover churn across all 3 controllers; track takeovers so we can verify
        // the latest entries within the 32-entry dedup window still deduplicate.
        var takeoverRecords: [(controller: ControllerID, opID: OperationID)] = []
        for turn in 0..<24 {
            let newOwner = [ctrlB, ctrlC, ctrlA][turn % 3]
            let opID = OperationID("takeover-turn-\(turn)")
            let resp = authority.takeover(
                by: newOwner,
                sessionID: sessionID,
                operationID: opID,
                at: Self.baseTime.addingTimeInterval(2_000 + Double(turn))
            )
            #expect(resp.outcome == .applied)
            #expect(authority.activeControllerID == newOwner)
            takeoverRecords.append((newOwner, opID))
        }

        // Replaying an earlier takeover OperationID (still within the 32-entry window) must return .duplicate
        // and must NOT steal ownership back from the current owner!
        let currentOwner = authority.activeControllerID
        let currentRev = authority.revision
        for (controller, opID) in takeoverRecords.suffix(16) {
            let dupTakeover = authority.takeover(by: controller, sessionID: sessionID, operationID: opID)
            #expect(dupTakeover.outcome == .duplicate)
            #expect(authority.activeControllerID == currentOwner)
            #expect(authority.revision == currentRev)
        }
    }

    @Test func repeatedDisconnectReconnectCyclesOverMultiHourIntervals() throws {
        let sessionID = SessionID("stress-reconnect")
        let controller = ControllerID("iphone-endurance")

        var authority = ReceiverSessionAuthority(sessionID: sessionID, now: Self.baseTime)
        var sender = SenderSessionReconciler(controllerID: controller)

        let initialLoad = sender.prepareCommand(
            .load(try mediaURL("ep-0"), title: "Episode 0"),
            sessionID: sessionID,
            operationID: OperationID("initial-load")
        )
        let initialResp = authority.apply(initialLoad, at: Self.baseTime)
        #expect(sender.reconcile(initialResp) == .accepted(initialResp.snapshot))

        for cycle in 1...12 {
            let cycleStart = Self.baseTime.addingTimeInterval(Double(cycle) * 3 * 3600)

            // Queue a .load and a .seek while connected, then drop connection before delivery.
            _ = sender.prepareCommand(
                .load(try mediaURL("dropped-load-\(cycle)"), title: "Dropped \(cycle)"),
                sessionID: sessionID,
                operationID: OperationID("dropped-load-\(cycle)")
            )
            _ = sender.prepareCommand(
                .seek(Double(cycle * 60)),
                sessionID: sessionID,
                operationID: OperationID("pending-seek-\(cycle)")
            )
            #expect(sender.pendingOperations.count >= 2)

            sender.handleDisconnect()
            authority.markDisconnected(at: cycleStart)
            #expect(sender.connectionState == .disconnected)
            #expect(authority.queue.phase == .disconnected)
            // Verify .load was purged from pendingOperations on disconnect.
            #expect(!sender.pendingOperations.contains {
                if case .load = $0.command { return true }
                return false
            })

            // Receiver advances independently while sender is away for hours.
            let receiverAdvanceTime = cycleStart.addingTimeInterval(5_400)
            let targetTitle = "Episode \(cycle)"
            _ = authority.apply(
                SessionCommandEnvelope(
                    sessionID: sessionID,
                    operationID: OperationID("rx-enqueue-\(cycle)"),
                    controllerID: controller,
                    command: .enqueue(try mediaURL("ep-\(cycle)"), title: targetTitle)
                ),
                at: receiverAdvanceTime
            )
            _ = authority.apply(
                SessionCommandEnvelope(
                    sessionID: sessionID,
                    operationID: OperationID("rx-next-\(cycle)"),
                    controllerID: controller,
                    command: .next
                ),
                at: receiverAdvanceTime.addingTimeInterval(1)
            )
            _ = authority.apply(
                SessionCommandEnvelope(
                    sessionID: sessionID,
                    operationID: OperationID("rx-play-\(cycle)"),
                    controllerID: controller,
                    command: .play
                ),
                at: receiverAdvanceTime.addingTimeInterval(2)
            )
            _ = authority.apply(
                SessionCommandEnvelope(
                    sessionID: sessionID,
                    operationID: OperationID("rx-seek-\(cycle)"),
                    controllerID: controller,
                    command: .seek(Double(cycle * 120))
                ),
                at: receiverAdvanceTime.addingTimeInterval(3)
            )

            // Reconnect must emit .status and never replay dropped .load commands.
            let reconnectTime = cycleStart.addingTimeInterval(10_000)
            let reconnectEnv = sender.beginReconnect(
                sessionID: sessionID,
                operationID: OperationID("reconnect-\(cycle)")
            )
            #expect(reconnectEnv.command == .status)
            #expect(sender.connectionState == .reconnecting)
            #expect(!sender.pendingOperations.contains {
                if case .load = $0.command { return true }
                return false
            })

            let statusResp = authority.readStatus(at: reconnectTime)
            #expect(sender.reconcile(statusResp) == .accepted(statusResp.snapshot))
            #expect(sender.connectionState == .connected)
            #expect(sender.authoritativeSnapshot?.revision == authority.revision)
            #expect(sender.authoritativeSnapshot?.queue.items.last?.title == targetTitle)
            #expect(sender.authoritativeSnapshot?.queue.phase == .playing)
            #expect(sender.authoritativeSnapshot?.positionSeconds == Double(cycle * 120))
        }
    }

    @Test func receiverSessionRestartMidFlightRecovery() throws {
        let oldSession = SessionID("session-before-restart")
        let newSession = SessionID("session-after-restart")
        let controller = ControllerID("iphone-midflight")

        var oldAuthority = ReceiverSessionAuthority(sessionID: oldSession, now: Self.baseTime)
        var sender = SenderSessionReconciler(controllerID: controller)

        // Establish old session up to revision 5.
        let loadResp = oldAuthority.apply(
            sender.prepareCommand(.load(try mediaURL("old-film"), title: "Old Film"), sessionID: oldSession),
            at: Self.baseTime
        )
        #expect(sender.reconcile(loadResp) == .accepted(loadResp.snapshot))
        for i in 1...4 {
            let resp = oldAuthority.apply(
                sender.prepareCommand(.seek(Double(i * 15)), sessionID: oldSession),
                at: Self.baseTime.addingTimeInterval(Double(i))
            )
            #expect(sender.reconcile(resp) == .accepted(resp.snapshot))
        }
        #expect(sender.authoritativeSnapshot?.revision == SessionRevision(5))

        // Sender queues multiple mid-flight operations targeting the old session.
        let midFlightLoad = sender.prepareCommand(
            .load(try mediaURL("midflight-load"), title: "Midflight"),
            sessionID: oldSession,
            operationID: OperationID("mid-load")
        )
        let midFlightSeek = sender.prepareCommand(
            .seek(99),
            sessionID: oldSession,
            operationID: OperationID("mid-seek")
        )
        #expect(sender.pendingOperations.count == 2)

        // Receiver restarts with a brand-new SessionID.
        var restartedAuthority = ReceiverSessionAuthority(
            sessionID: newSession,
            now: Self.baseTime.addingTimeInterval(60)
        )

        // Mid-flight command sent while still .connected hits sessionMismatch; sender ignores stale session.
        let mismatchWhileConnected = restartedAuthority.apply(
            midFlightSeek,
            at: Self.baseTime.addingTimeInterval(61)
        )
        #expect(mismatchWhileConnected.outcome == .rejected(.sessionMismatch(expected: newSession, received: oldSession)))
        #expect(sender.reconcile(mismatchWhileConnected) == .ignoredStaleSession(expected: oldSession, received: newSession))
        #expect(sender.authoritativeSnapshot?.sessionID == oldSession)

        // Sender enters disconnect/reconnect lifecycle; .load is dropped before reconnect.
        sender.handleDisconnect()
        #expect(!sender.pendingOperations.contains { $0.operationID == midFlightLoad.operationID })

        let reconnectEnv = sender.beginReconnect(sessionID: oldSession)
        #expect(reconnectEnv.command == .status)
        let reconnectResp = restartedAuthority.apply(reconnectEnv, at: Self.baseTime.addingTimeInterval(62))
        guard case .rejected(.sessionMismatch(let expected, let received), let replacementSnapshot) = sender.reconcile(reconnectResp) else {
            Issue.record("Expected sessionMismatch rejection with replacement snapshot")
            return
        }
        #expect(expected == newSession)
        #expect(received == oldSession)

        // Adopting the new session resets connectionState to .connected and purges old-session pending operations.
        sender.adoptSession(replacementSnapshot)
        #expect(sender.connectionState == .connected)
        #expect(sender.authoritativeSnapshot?.sessionID == newSession)
        #expect(sender.pendingOperations.isEmpty)

        // Subsequent commands target the new session and succeed.
        let freshEnv = sender.prepareCommand(.load(try mediaURL("new-film"), title: "New Film"), sessionID: newSession)
        let freshResp = restartedAuthority.apply(freshEnv, at: Self.baseTime.addingTimeInterval(63))
        #expect(freshResp.outcome == .applied)
        #expect(sender.reconcile(freshResp) == .accepted(freshResp.snapshot))
        #expect(sender.authoritativeSnapshot?.revision == SessionRevision(1))
        #expect(sender.authoritativeSnapshot?.queue.current?.title == "New Film")
    }
}
