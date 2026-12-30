import Foundation
import Testing
@testable import CastCore

@Test func authorityIndexStaysSynchronizedAcrossEnqueueRemovalsAndPrivateCleanup() throws {
    let sessionID = SessionID("session-index-test")
    let controller = ControllerID("controller-a")
    var authority = ReceiverSessionAuthority(sessionID: sessionID)

    func send(_ command: ReceiverCommand, op: String) -> SessionResponse {
        authority.apply(
            SessionCommandEnvelope(
                sessionID: sessionID,
                operationID: OperationID(op),
                controllerID: controller,
                command: command
            )
        )
    }

    let u0 = URL(string: "https://cdn.example.org/0.m3u8")!
    let u1 = URL(string: "https://cdn.example.org/1.m3u8")!
    let u2 = URL(string: "https://cdn.example.org/2.m3u8")!
    let u3 = URL(string: "https://cdn.example.org/3.m3u8")!

    _ = send(.load(u0, title: "Zero", isPrivate: false), op: "op-load")
    _ = send(.enqueue(u1, title: "One", isPrivate: true), op: "op-enq-1")
    _ = send(.enqueue(u2, title: "Two", isPrivate: false), op: "op-enq-2")
    _ = send(.enqueue(u3, title: "Three", isPrivate: false), op: "op-enq-3")

    // Duplicate enqueue must be O(1) no-op without advancing revision.
    let revBeforeDup = authority.revision
    let dupResp = send(.enqueue(u2, title: "Two", isPrivate: false), op: "op-enq-dup")
    #expect(dupResp.outcome == .applied)
    #expect(authority.revision == revBeforeDup)
    #expect(authority.queue.items.count == 4)

    let id0 = try #require(authority.itemID(at: 0))
    let id1 = try #require(authority.itemID(at: 1))
    let id2 = try #require(authority.itemID(at: 2))
    let id3 = try #require(authority.itemID(at: 3))

    // Play index 2, then remove index 0 -> indices shift cleanly and id2 stays active at index 1.
    _ = send(.playItem(id2), op: "op-play-2")
    #expect(authority.playbackIndex == 2)
    #expect(authority.currentItemID == id2)

    _ = send(.removeItem(id0), op: "op-rm-0")
    #expect(authority.playbackIndex == 1)
    #expect(authority.currentItemID == id2)

    // Remove private item (id1 at index 0) -> id2 shifts to 0, id3 shifts to 1.
    authority.removePrivateItems()
    #expect(authority.queue.items.count == 2)
    #expect(authority.playbackIndex == 0)
    #expect(authority.currentItemID == id2)

    // Verify shifted index lookup for id3 works and removed id1 is ignored.
    _ = send(.playItem(id3), op: "op-play-3")
    #expect(authority.playbackIndex == 1)
    #expect(authority.currentItemID == id3)

    let staleRemoveRev = authority.revision
    _ = send(.removeItem(id1), op: "op-rm-gone")
    #expect(authority.revision == staleRemoveRev)
}

@Test func senderReconcilerPendingIndexTracksLoadsAndAcknowledgements() throws {
    let sessionA = SessionID("session-a")
    let sessionB = SessionID("session-b")
    var reconciler = SenderSessionReconciler(maxPendingOperations: 4)

    let url = URL(string: "https://cdn.example.org/video.m3u8")!
    let loadEnv = reconciler.prepareCommand(.load(url, title: "Video"), sessionID: sessionA, operationID: OperationID("op-load"))
    let playEnv = reconciler.prepareCommand(.play, sessionID: sessionA, operationID: OperationID("op-play"))
    #expect(reconciler.pendingOperations.count == 2)

    // Foreign acknowledgement leaves pending operations intact.
    let snap1 = SessionSnapshot(sessionID: sessionA, revision: SessionRevision(1), activeControllerID: reconciler.controllerID, queue: PlaybackQueue())
    _ = reconciler.reconcile(SessionResponse(snapshot: snap1, acknowledgedOperationID: OperationID("unknown"), outcome: .applied))
    #expect(reconciler.pendingOperations.count == 2)

    // Settling the load removes it and drops pendingLoadCount to 0.
    let snap2 = SessionSnapshot(sessionID: sessionA, revision: SessionRevision(2), activeControllerID: reconciler.controllerID, queue: PlaybackQueue())
    _ = reconciler.reconcile(SessionResponse(snapshot: snap2, acknowledgedOperationID: loadEnv.operationID, outcome: .applied))
    #expect(reconciler.pendingOperations.map(\.operationID) == [playEnv.operationID])

    // Disconnect with zero pending loads leaves `.play` intact.
    reconciler.handleDisconnect()
    #expect(reconciler.pendingOperations.map(\.operationID) == [playEnv.operationID])

    // New load is dropped on reconnect, then adopting sessionB clears remaining sessionA ops.
    _ = reconciler.prepareCommand(.load(url, title: "Retry"), sessionID: sessionA, operationID: OperationID("op-load-2"))
    _ = reconciler.beginReconnect(sessionID: sessionA)
    #expect(reconciler.pendingOperations.map(\.operationID) == [playEnv.operationID])

    let snapB = SessionSnapshot(sessionID: sessionB, revision: SessionRevision(1), activeControllerID: nil, queue: PlaybackQueue())
    reconciler.adoptSession(snapB)
    #expect(reconciler.pendingOperations.isEmpty)
}
