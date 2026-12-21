import Foundation
import Testing
@testable import CastCore

@Test func multiviewCommandsValidateSourcesAndRoundTrip() throws {
    let id = UUID()
    let commands: [ReceiverCommand] = [.addView(URL(string: "https://example.org/live.m3u8")!, title: "Live"), .removeView(id), .focusAudio(id), .expandView(id), .restoreGrid, .exitMultiview, .retryView(id)]
    for command in commands {
        #expect(command.isValid)
        #expect(try JSONDecoder().decode(ReceiverCommand.self, from: JSONEncoder().encode(command)) == command)
    }
    #expect(!ReceiverCommand.addView(URL(string: "file:///private/session")!, title: "Invalid").isValid)
    #expect(!ReceiverCommand.addView(URL(string: "https://example.org/a.mp4")!, title: String(repeating: "a", count: 2049)).isValid)
}

@Test func addViewPrivacyRoundTripsAndOldPayloadsDecodeAsNotPrivate() throws {
    let url = URL(string: "https://example.org/live.m3u8")!
    for isPrivate in [true, false] {
        let command = ReceiverCommand.addView(url, title: "Live", isPrivate: isPrivate)
        let decoded = try JSONDecoder().decode(ReceiverCommand.self, from: JSONEncoder().encode(command))
        #expect(decoded == command)
        #expect(command.isValid)
    }
    let legacy = Data(#"{"addView":{"_0":"https://example.org/live.m3u8","title":"Live"}}"#.utf8)
    #expect(try JSONDecoder().decode(ReceiverCommand.self, from: legacy) == .addView(url, title: "Live", isPrivate: false))
    // Non-private commands keep the legacy wire shape.
    #expect(!String(decoding: try JSONEncoder().encode(ReceiverCommand.addView(url, title: "Live")), as: UTF8.self).contains("isPrivate"))
    #expect(!ReceiverCommand.addView(URL(string: "file:///x")!, title: "Bad", isPrivate: true).isValid)
}

@Test func privateCleanupPolicyOnlyRemovesContentWhenOwnerLeavesOrIsReplaced() {
    let owner = ControllerID("owner")
    let other = ControllerID("other")
    #expect(PrivateSessionCleanupPolicy.shouldCleanUpOnDisconnect(disconnecting: owner, owner: owner))
    #expect(!PrivateSessionCleanupPolicy.shouldCleanUpOnDisconnect(disconnecting: other, owner: owner))
    #expect(PrivateSessionCleanupPolicy.shouldCleanUpOnDisconnect(disconnecting: other, owner: nil))
    #expect(PrivateSessionCleanupPolicy.shouldCleanUpOnTakeover(previousOwner: owner, newOwner: other))
    #expect(PrivateSessionCleanupPolicy.shouldCleanUpOnTakeover(previousOwner: nil, newOwner: other))
    #expect(!PrivateSessionCleanupPolicy.shouldCleanUpOnTakeover(previousOwner: owner, newOwner: owner))
}

@Test func preflightRejectsNonOwnersAndStaleRevisionsWithoutMutating() {
    let session = SessionID("s")
    let owner = ControllerID("owner")
    let other = ControllerID("other")
    let url = URL(string: "https://example.org/a.mp4")!
    var authority = ReceiverSessionAuthority(sessionID: session)
    _ = authority.apply(SessionCommandEnvelope(sessionID: session, controllerID: owner, command: .load(url, title: "A", isPrivate: true)))
    let before = authority.revision

    let intruder = SessionCommandEnvelope(sessionID: session, controllerID: other, command: .next)
    #expect(authority.preflightRejection(intruder)?.outcome == .rejected(.controllerConflict(activeController: owner, requestingController: other)))
    #expect(authority.acknowledgeWithoutApplying(intruder).outcome == .rejected(.controllerConflict(activeController: owner, requestingController: other)))

    let stale = SessionCommandEnvelope(sessionID: session, expectedRevision: SessionRevision(before.value + 5), controllerID: owner, command: .next)
    #expect(authority.preflightRejection(stale)?.outcome == .rejected(.staleRevision(current: before, expected: SessionRevision(before.value + 5))))

    let ok = SessionCommandEnvelope(sessionID: session, expectedRevision: before, operationID: OperationID("op"), controllerID: owner, command: .next)
    #expect(authority.preflightRejection(ok) == nil)
    let ack = authority.acknowledgeWithoutApplying(ok)
    #expect(ack.outcome == .applied)
    #expect(ack.acknowledgedOperationID == OperationID("op"))
    #expect(authority.revision == before)
    #expect(authority.activeControllerID == owner)
}
