import XCTest
import Network
import SwiftUI
import CastCore
@testable import OpenScreen

@MainActor
private final class ReceiverPeerObservation {
    var channel: SecureReceiverChannel?
    var commands: [ReceiverCommand] = []
}

private final class WorkGate: @unchecked Sendable {
    private let semaphore = DispatchSemaphore(value: 0)

    func wait(timeout: TimeInterval = 5) {
        _ = semaphore.wait(timeout: .now() + timeout)
    }

    func open() { semaphore.signal() }
}

private final class TrustWriteRecorder: @unchecked Sendable {
    private let lock = NSLock()
    private var count = 0
    private var completed: [Data] = []

    func beginWrite() -> Int {
        lock.lock()
        defer { lock.unlock() }
        count += 1
        return count
    }

    func completeWrite(_ data: Data) {
        lock.lock()
        completed.append(data)
        lock.unlock()
    }

    var writeCount: Int {
        lock.lock()
        defer { lock.unlock() }
        return count
    }

    var lastData: Data? {
        lock.lock()
        defer { lock.unlock() }
        return completed.last
    }
}

private final class MainActorWorkProbe: @unchecked Sendable {
    private let lock = NSLock()
    private var started = false
    private var running = false
    private var ranOnMainThread = false
    private var didPing = false
    private var pingedWhileRunning = false

    func beginWork() {
        lock.lock()
        started = true
        running = true
        ranOnMainThread = Thread.isMainThread
        lock.unlock()
    }

    func endWork() {
        lock.lock()
        running = false
        lock.unlock()
    }

    func ping() {
        lock.lock()
        didPing = true
        if running { pingedWhileRunning = true }
        lock.unlock()
    }

    var snapshot: (started: Bool, ranOnMainThread: Bool, didPing: Bool, pingedWhileRunning: Bool) {
        lock.lock()
        defer { lock.unlock() }
        return (started, ranOnMainThread, didPing, pingedWhileRunning)
    }
}

@MainActor
final class NativeReceiverModelTests: XCTestCase {
    func testConnectionSurvivesBrowsingAndControlsUseExistingAuthenticatedSession() async throws {
        let secret = try PairingSecret()
        let peer = ReceiverPeerObservation()
        let listener = try NWListener(using: SecureReceiverChannel.parameters(key: secret.bytes), on: .any)
        let name = "OpenScreen test \(UUID().uuidString)"
        listener.service = NWListener.Service(name: name, type: ReceiverWire.service)
        listener.newConnectionHandler = { connection in
            Task { @MainActor in
                let channel = SecureReceiverChannel(connection: connection)
                peer.channel = channel
                channel.onPacket = { packet in
                    if let command = packet.command { peer.commands.append(command) }
                    channel.send(ReceiverPacket(status: ReceiverStatus(phase: "Playing", multiviewLimit: 4)))
                }
                channel.start()
            }
        }
        listener.start(queue: .main)
        let model = NativeReceiverModel(mode: .legacyTest)
        defer { model.cancelPairing(); model.stopDiscovery(); peer.channel?.cancel(); listener.cancel() }
        model.search()
        try await waitUntil { model.destinations.contains { NativeReceiverModel.name($0) == name } }
        model.selected = model.destinations.first { NativeReceiverModel.name($0) == name }
        model.code = secret.code
        model.pair()
        try await waitUntil { model.connected && model.status?.multiviewLimit == 4 }
        model.stopDiscovery()
        XCTAssertTrue(model.connected, "Dismissing source controls must preserve the authenticated session")
        let url = try XCTUnwrap(URL(string: "https://example.org/authorized.mp4"))
        model.send(.addView(url, title: "Second browser source"), isPrivate: true)
        try await waitUntil { peer.commands.contains(.addView(url, title: "Second browser source")) }
        XCTAssertTrue(model.code.isEmpty)
        XCTAssertTrue(model.hasPrivateSources)
        model.closePrivateSession()
        XCTAssertFalse(model.connected)
        XCTAssertNil(model.status)
        XCTAssertFalse(model.hasPrivateSources)
    }
    func testApprovalModelRequiresTVAllowAndRememberedReconnectDoesNotAutoplay() async throws {
        let phoneIdentityNamespace = "org.openscreen.tests.model.approval.phone"
        let phoneTrustNamespace = "org.openscreen.tests.model.approval.phone-trust"
        let phoneTrust = try DeviceTrustStore(namespace: phoneTrustNamespace)
        try phoneTrust.forgetAll()
        defer { try? phoneTrust.forgetAll() }
        let tvIdentity = try DeviceIdentity.load(namespace: "org.openscreen.tests.model.approval.tv")
        let tvTrust = try DeviceTrustStore(namespace: "org.openscreen.tests.model.approval.tv-trust", inMemory: true)
        let name = "OpenScreen approval \(UUID().uuidString)"
        let server = ReceiverApprovalServer(identity: tvIdentity, trustStore: tvTrust, displayName: name)
        let peer = ReceiverPeerObservation()
        let currentID = UUID()
        var fixtureStatus = ReceiverStatus(phase: "Idle", queueCount: 2, currentID: currentID)
        server.statusProvider = { fixtureStatus }
        server.onCommand = { command in
            peer.commands.append(command)
            if command == .pause { fixtureStatus.phase = "Paused" }
            return fixtureStatus
        }
        var model = NativeReceiverModel(identityNamespace: phoneIdentityNamespace, trustNamespace: phoneTrustNamespace)
        defer { model.cancelPairing(); model.stopDiscovery(); server.stop() }
        server.start()
        try await waitUntil { server.isListening }
        model.search()
        try await waitUntil { model.destinations.contains { NativeReceiverModel.name($0) == name } }
        XCTAssertTrue(server.isAdvertised, "A bound listener alone must not be reported as advertised")
        let destination = try XCTUnwrap(model.destinations.first { NativeReceiverModel.name($0) == name })
        model.connect(to: destination)
        try await waitUntil { server.pending != nil && model.awaitingApproval }
        let approval = try XCTUnwrap(server.pending)
        XCTAssertFalse(model.connected)
        XCTAssertNil(model.status)
        XCTAssertTrue(peer.commands.isEmpty, "Choosing a TV must not send control or load a source before approval")
        XCTAssertTrue(tvTrust.records.isEmpty)
        XCTAssertTrue(model.rememberedTVs.isEmpty)
        model.send(.play)
        XCTAssertTrue(peer.commands.isEmpty)

        server.approvePending(requestID: approval.id)
        try await waitUntil { model.connected && model.status?.currentID == currentID }
        XCTAssertFalse(model.awaitingApproval)
        XCTAssertEqual(model.status?.queueCount, 2)
        XCTAssertTrue(peer.commands.allSatisfy { $0 == .status }, "Approval may request status, but must never auto-load or play")
        XCTAssertTrue(tvTrust.contains(fingerprint: approval.fingerprint))
        XCTAssertTrue(try DeviceTrustStore(namespace: phoneTrustNamespace).contains(fingerprint: tvIdentity.fingerprint))
        model.send(.pause)
        try await waitUntil { peer.commands.contains(.pause) && model.status?.phase == "Paused" }
        model.cancelPairing()
        model.stopDiscovery()
        XCTAssertFalse(model.connected)
        XCTAssertNil(model.status)

        let commandsBeforeReconnect = peer.commands.count
        model = NativeReceiverModel(identityNamespace: phoneIdentityNamespace, trustNamespace: phoneTrustNamespace)
        try await waitUntil { model.rememberedTVs.map(\.fingerprint) == [tvIdentity.fingerprint] }
        model.search()
        try await waitUntil { model.destinations.contains { NativeReceiverModel.name($0) == name } }
        model.connect(to: try XCTUnwrap(model.destinations.first { NativeReceiverModel.name($0) == name }))
        try await waitUntil { model.connected && model.status?.currentID == currentID && model.status?.phase == "Paused" }
        XCTAssertNil(server.pending, "A recreated sender with persisted identity and trust must reconnect without TV approval")
        XCTAssertEqual(model.status?.queueCount, 2)
        XCTAssertTrue(peer.commands.dropFirst(commandsBeforeReconnect).allSatisfy { $0 == .status }, "Reconnection must retrieve status without auto-loading or starting playback")
        server.forget(fingerprint: approval.fingerprint)
        try await waitUntil { !model.connected && model.status == nil }
        XCTAssertFalse(tvTrust.contains(fingerprint: approval.fingerprint))
    }

    func testLaunchLoadsTrustOffMainActorWithoutBlockingUI() async throws {
        let gate = WorkGate()
        let probe = MainActorWorkProbe()
        let namespace = "org.openscreen.tests.model.responsive.launch.trust"
        let clock = ContinuousClock()
        let started = clock.now
        let model = NativeReceiverModel(
            identityNamespace: "org.openscreen.tests.model.responsive.launch.identity",
            trustNamespace: namespace,
            trustRecordsLoader: { _, _ in
                probe.beginWork()
                gate.wait()
                probe.endWork()
                return []
            }
        )
        let elapsed = started.duration(to: clock.now)
        defer { gate.open() }
        XCTAssertLessThan(elapsed, .seconds(1), "Launching the receiver model must not block while trust is read")
        try await waitUntil { probe.snapshot.started }
        Task { @MainActor in probe.ping() }
        try await waitUntil { probe.snapshot.didPing }
        let snapshot = probe.snapshot
        XCTAssertFalse(snapshot.ranOnMainThread, "Trust loading at launch must run off the main actor")
        XCTAssertTrue(snapshot.pingedWhileRunning, "The main actor must stay responsive while trust loads at launch")
        gate.open()
        try? await Task.sleep(for: .milliseconds(100))
    }

    func testConnectLoadsIdentityOffMainActorWithoutBlockingUI() async throws {
        let fingerprint = String(repeating: "a", count: 64)
        let name = "OpenScreen slow identity \(UUID().uuidString)"
        let listener = try NWListener(using: .tcp, on: .any)
        listener.service = NWListener.Service(
            name: name,
            type: ReceiverWire.approvalService,
            txtRecord: NWTXTRecord(["id": fingerprint, "version": "2"])
        )
        listener.newConnectionHandler = { connection in connection.cancel() }
        listener.start(queue: .main)
        let gate = WorkGate()
        let probe = MainActorWorkProbe()
        let trust = try DeviceTrustStore(namespace: "org.openscreen.tests.model.responsive.trust", inMemory: true)
        let model = NativeReceiverModel(
            identityNamespace: "org.openscreen.tests.model.responsive.identity",
            trustNamespace: "org.openscreen.tests.model.responsive.trust",
            inMemoryTrust: true,
            trustStore: trust,
            identityLoader: { _ in
                probe.beginWork()
                gate.wait()
                probe.endWork()
                return try DeviceIdentity.ephemeral(commonName: "OpenScreen Test Phone")
            }
        )
        defer {
            gate.open()
            model.cancelPairing()
            model.stopDiscovery()
            listener.cancel()
        }
        model.search()
        try await waitUntil { model.destinations.contains { NativeReceiverModel.name($0) == name } }
        let destination = try XCTUnwrap(model.destinations.first { NativeReceiverModel.name($0) == name })
        let clock = ContinuousClock()
        let started = clock.now
        model.connect(to: destination)
        let elapsed = started.duration(to: clock.now)
        XCTAssertTrue(model.awaitingApproval, "Selection must show the waiting-for-approval UI immediately")
        XCTAssertLessThan(elapsed, .seconds(1), "connect(to:) must not block while loading the secure identity")
        try await waitUntil { probe.snapshot.started }
        Task { @MainActor in probe.ping() }
        try await waitUntil { probe.snapshot.didPing }
        let snapshot = probe.snapshot
        XCTAssertFalse(snapshot.ranOnMainThread, "Secure identity loading must run off the main actor")
        XCTAssertTrue(snapshot.pingedWhileRunning, "The main actor must stay responsive while identity loading runs")
        gate.open()
        try? await Task.sleep(for: .milliseconds(100))
    }

    func testAcceptedApprovalPersistsTrustOffMainActorWithoutBlockingUI() async throws {
        let tvIdentity = try DeviceIdentity.ephemeral(commonName: "OpenScreen Test TV")
        let phoneIdentity = try DeviceIdentity.ephemeral(commonName: "OpenScreen Test Phone")
        let tvTrust = try DeviceTrustStore(namespace: "org.openscreen.tests.model.responsive.tv-trust", inMemory: true)
        let name = "OpenScreen slow trust \(UUID().uuidString)"
        let server = ReceiverApprovalServer(identity: tvIdentity, trustStore: tvTrust, displayName: name)
        // Push status immediately after accepting, as the real receiver does while trust is saved.
        server.statusProvider = { ReceiverStatus(phase: "Playing") }
        server.onCommand = { _ in ReceiverStatus(phase: "Playing") }
        let gate = WorkGate()
        let probe = MainActorWorkProbe()
        let trustNamespace = "tests.responsive.\(UUID().uuidString.lowercased())"
        let trust = try DeviceTrustStore(namespace: trustNamespace, keychainWriter: { _, _ in
            probe.beginWork()
            gate.wait()
            probe.endWork()
        })
        let model = NativeReceiverModel(
            identityNamespace: "org.openscreen.tests.model.responsive.identity",
            trustNamespace: trustNamespace,
            trustStore: trust,
            identity: phoneIdentity
        )
        defer {
            gate.open()
            model.cancelPairing()
            model.stopDiscovery()
            server.stop()
        }
        server.start()
        try await waitUntil { server.isListening }
        model.search()
        try await waitUntil { model.destinations.contains { NativeReceiverModel.name($0) == name } }
        model.connect(to: try XCTUnwrap(model.destinations.first { NativeReceiverModel.name($0) == name }))
        try await waitUntil { server.pending != nil && model.awaitingApproval }
        let approval = try XCTUnwrap(server.pending)
        server.approvePending(requestID: approval.id)
        try await waitUntil { probe.snapshot.started }
        Task { @MainActor in probe.ping() }
        try await waitUntil { probe.snapshot.didPing }
        let snapshot = probe.snapshot
        XCTAssertFalse(snapshot.ranOnMainThread, "Trust persistence must run off the main actor")
        XCTAssertTrue(snapshot.pingedWhileRunning, "The main actor must stay responsive while trust is persisted")
        gate.open()
        try await waitUntil { model.connected }
        XCTAssertTrue(trust.contains(fingerprint: tvIdentity.fingerprint))
    }

    func testForgettingDeviceDuringApprovalPersistenceCannotResurrectTrust() async throws {
        let namespace = "tests.trust-race.\(UUID().uuidString.lowercased())"
        let gate = WorkGate()
        let recorder = TrustWriteRecorder()
        let store = try DeviceTrustStore(namespace: namespace, keychainWriter: { data, _ in
            let call = recorder.beginWrite()
            if call == 1 { gate.wait() }
            recorder.completeWrite(data)
        })
        let forgotten = String(repeating: "e", count: 64)
        let remember = Task { @MainActor in
            try await store.rememberAsync(fingerprint: forgotten, name: "Phone")
        }
        try await waitUntil { recorder.writeCount == 1 }
        DispatchQueue.global().asyncAfter(deadline: .now() + 0.2) { gate.open() }
        try store.forget(fingerprint: forgotten)
        try await remember.value
        XCTAssertFalse(store.contains(fingerprint: forgotten), "Forgetting a device must not be undone by an in-flight approval write")
        let lastData = try XCTUnwrap(recorder.lastData)
        let decoded = try JSONDecoder().decode([TrustedDevice].self, from: lastData)
        XCTAssertTrue(decoded.isEmpty, "The last Keychain write must be the revocation, not the stale approval")
    }

    func testControllerConflictSetsStateAndTakeoverControlClearsIt() async throws {
        var authority = ReceiverSessionAuthority(sessionID: SessionID("session-conflict-\(UUID().uuidString)"))
        let otherController = ControllerID("other-controller")
        _ = authority.takeover(by: otherController, sessionID: authority.sessionID)
        var recorded: [(command: ReceiverCommand, takeover: Bool)] = []
        let fixture = try await startConnectedConflictModel(tag: "conflict") { command, controllerID, metadata in
            recorded.append((command, metadata?.takeover ?? false))
            let response: SessionResponse
            if let metadata, metadata.takeover {
                response = authority.takeover(by: controllerID, sessionID: metadata.sessionID, operationID: metadata.operationID)
            } else if let metadata {
                response = authority.apply(SessionCommandEnvelope(
                    sessionID: metadata.sessionID,
                    expectedRevision: metadata.expectedRevision,
                    operationID: metadata.operationID,
                    controllerID: controllerID,
                    command: command
                ))
            } else {
                response = SessionResponse(snapshot: authority.snapshot(), acknowledgedOperationID: nil, outcome: .applied)
            }
            return (ReceiverStatus(phase: "Playing"), SessionResponseWire(from: response))
        }
        let model = fixture.model
        defer { model.cancelPairing(); model.stopDiscovery(); fixture.server.stop() }
        XCTAssertFalse(model.hasControllerConflict)

        model.send(.pause)
        try await waitUntil { model.hasControllerConflict }
        XCTAssertEqual(model.message, "Another phone is controlling this TV.")

        // A passive status read while the other phone still owns the TV must not clear the conflict.
        model.send(.status)
        try await waitUntil { recorded.filter { $0.command == .status && !$0.takeover }.count >= 2 }
        XCTAssertTrue(model.hasControllerConflict)

        model.takeoverControl()
        try await waitUntil { !model.hasControllerConflict }
        XCTAssertTrue(recorded.contains { $0.command == .status && $0.takeover })
        XCTAssertEqual(authority.activeControllerID, model.reconciler.controllerID)

        model.send(.pause)
        try await waitUntil { recorded.filter { $0.command == .pause }.count == 2 }
        XCTAssertFalse(model.hasControllerConflict)
    }

    func testActiveControllerReleaseAndSessionMismatchClearConflictWithoutWedgingQueue() async throws {
        var authority = ReceiverSessionAuthority(sessionID: SessionID("session-release-\(UUID().uuidString)"))
        let otherController = ControllerID("other-controller")
        _ = authority.takeover(by: otherController, sessionID: authority.sessionID)
        var recorded: [(command: ReceiverCommand, takeover: Bool)] = []
        let fixture = try await startConnectedConflictModel(tag: "release") { command, controllerID, metadata in
            recorded.append((command, metadata?.takeover ?? false))
            let response: SessionResponse
            if let metadata, metadata.takeover {
                // Mirror ReceiverHost's "takeover:<id>" operationID prefix when takeover rejects on a restarted TV.
                response = authority.takeover(
                    by: controllerID,
                    sessionID: metadata.sessionID,
                    operationID: OperationID("takeover:\(metadata.operationID.rawValue)")
                )
            } else if let metadata, metadata.sessionID != authority.sessionID {
                response = SessionResponse(
                    snapshot: authority.snapshot(),
                    acknowledgedOperationID: metadata.operationID,
                    outcome: .rejected(.sessionMismatch(expected: authority.sessionID, received: metadata.sessionID))
                )
            } else if let metadata {
                response = authority.apply(SessionCommandEnvelope(
                    sessionID: metadata.sessionID,
                    expectedRevision: metadata.expectedRevision,
                    operationID: metadata.operationID,
                    controllerID: controllerID,
                    command: command
                ))
            } else {
                response = SessionResponse(snapshot: authority.snapshot(), acknowledgedOperationID: nil, outcome: .applied)
            }
            return (ReceiverStatus(phase: "Playing"), SessionResponseWire(from: response))
        }
        let model = fixture.model
        defer { model.cancelPairing(); model.stopDiscovery(); fixture.server.stop() }

        model.send(.pause)
        try await waitUntil { model.hasControllerConflict }

        // When the active controller releases ownership, a status response with activeControllerID == nil clears conflict.
        authority.releaseOwnership(ifHeldBy: otherController)
        model.send(.status)
        try await waitUntil { !model.hasControllerConflict }
        XCTAssertNotEqual(model.message, "Another phone is controlling this TV.")

        // Reconnect against a restarted TV authority (new sessionID): adopts new session without wedging commands.
        model.cancelPairing()
        authority = ReceiverSessionAuthority(sessionID: SessionID("session-restarted-\(UUID().uuidString)"))
        model.search()
        try await waitUntil { model.destinations.contains { NativeReceiverModel.name($0) == fixture.name } }
        model.connect(to: try XCTUnwrap(model.destinations.first { NativeReceiverModel.name($0) == fixture.name }))
        try await waitUntil { model.connected && model.reconciler.authoritativeSnapshot?.sessionID == authority.sessionID }

        model.send(.play)
        try await waitUntil { recorded.contains { $0.command == .play } }
        XCTAssertFalse(model.hasControllerConflict)
    }

    func testDisconnectClearsControllerConflict() async throws {
        var authority = ReceiverSessionAuthority(sessionID: SessionID("session-conflict-reset-\(UUID().uuidString)"))
        _ = authority.takeover(by: ControllerID("other-controller"), sessionID: authority.sessionID)
        let fixture = try await startConnectedConflictModel(tag: "conflict-reset") { command, controllerID, metadata in
            let response: SessionResponse
            if let metadata {
                response = authority.apply(SessionCommandEnvelope(
                    sessionID: metadata.sessionID,
                    expectedRevision: metadata.expectedRevision,
                    operationID: metadata.operationID,
                    controllerID: controllerID,
                    command: command
                ))
            } else {
                response = SessionResponse(snapshot: authority.snapshot(), acknowledgedOperationID: nil, outcome: .applied)
            }
            return (ReceiverStatus(phase: "Playing"), SessionResponseWire(from: response))
        }
        let model = fixture.model
        defer { model.cancelPairing(); model.stopDiscovery(); fixture.server.stop() }

        model.send(.pause)
        try await waitUntil { model.hasControllerConflict }

        model.cancelPairing()
        XCTAssertFalse(model.connected)
        XCTAssertFalse(model.hasControllerConflict)
    }

    func testADroppedTVIsOneTapAwayWithoutApprovalOrPlayback() async throws {
        var authority = try authorityWithThreeVideos()
        var recorded: [ReceiverCommand] = []
        let fixture = try await startRemote(tag: "reconnect", reportsQueue: true, authority: { authority },
                                            update: { authority = $0 }, record: { recorded.append($0) })
        let model = fixture.model
        defer { model.cancelPairing(); model.stopDiscovery(); fixture.server.stop() }
        let fingerprint = try XCTUnwrap(model.selectedFingerprint)
        XCTAssertFalse(model.canReconnect, "A connected TV has nothing to reconnect")
        model.send(.pause)
        try await waitUntil { recorded.contains(.pause) }

        try await dropTV(fixture)
        XCTAssertTrue(model.canReconnect)
        XCTAssertEqual(model.lostTV?.name, fixture.name)
        XCTAssertEqual(model.lostTV?.fingerprint, fingerprint)

        try await returnTV(fixture)
        let sentBefore = recorded.count
        model.reconnect()
        XCTAssertTrue(model.awaitingApproval)
        XCTAssertFalse(model.canReconnect, "A second tap must not start another connection")
        try await waitUntil { model.connected && recorded.count > sentBefore }
        XCTAssertNil(fixture.server.pending, "A remembered TV must not ask for approval again")
        XCTAssertTrue(recorded.dropFirst(sentBefore).allSatisfy { $0 == .status }, "Reconnecting may only ask for status")
        XCTAssertNil(model.lostTV)
        XCTAssertFalse(model.canReconnect)
    }

    func testReconnectFindsATVThatIsNoLongerSelected() async throws {
        let fixture = try await startPlayingTV(tag: "reconnect-search")
        let model = fixture.model
        defer { model.cancelPairing(); model.stopDiscovery(); fixture.server.stop() }
        try await dropTV(fixture)
        try await returnTV(fixture)
        model.stopDiscovery()
        model.destinations = []
        model.selected = nil

        model.reconnect()
        XCTAssertFalse(model.awaitingApproval, "There is no TV to connect to until discovery finds it")
        XCTAssertEqual(model.message, "Looking for \(fixture.name)…")
        // Opening the receiver panel starts its own search, which must not end this one.
        model.search()
        XCTAssertEqual(model.message, "Looking for \(fixture.name)…")
        try await waitUntil { model.connected }
        XCTAssertNil(fixture.server.pending)
        XCTAssertFalse(model.isFindingLostTV)
    }

    func testReconnectSaysWhenTheTVCannotBeFound() async throws {
        let fixture = try await startPlayingTV(tag: "reconnect-missing")
        let model = fixture.model
        defer { model.cancelPairing(); model.stopDiscovery(); fixture.server.stop() }
        try await dropTV(fixture)
        model.stopDiscovery()
        model.destinations = []
        model.selected = nil

        model.reconnect()
        try await waitUntil { model.message == "Could not find \(fixture.name). Check that it is on and on the same Wi-Fi." }
        XCTAssertFalse(model.connected)
        XCTAssertFalse(model.isFindingLostTV, "A TV that comes back later must not connect by itself")
        XCTAssertTrue(model.canReconnect, "The person can try again")
    }

    func testDisconnectingOrForgettingTheTVEndsTheReconnectOffer() async throws {
        let left = try await startPlayingTV(tag: "reconnect-left")
        defer { left.model.cancelPairing(); left.model.stopDiscovery(); left.server.stop() }
        try await dropTV(left)
        XCTAssertTrue(left.model.canReconnect)
        left.model.cancelPairing()
        XCTAssertFalse(left.model.canReconnect)
        left.model.reconnect()
        XCTAssertFalse(left.model.awaitingApproval, "There is no TV to go back to")

        let forgotten = try await startPlayingTV(tag: "reconnect-forgotten")
        defer { forgotten.model.cancelPairing(); forgotten.model.stopDiscovery(); forgotten.server.stop() }
        let fingerprint = try XCTUnwrap(forgotten.model.selectedFingerprint)
        try await dropTV(forgotten)
        forgotten.model.forgetTV(fingerprint: String(repeating: "f", count: 64))
        XCTAssertTrue(forgotten.model.canReconnect, "Forgetting another TV leaves this one alone")
        forgotten.model.forgetTV(fingerprint: fingerprint)
        XCTAssertFalse(forgotten.model.canReconnect)
    }

    func testLeavingByChoiceDoesNotOfferReconnect() async throws {
        let fixture = try await startPlayingTV(tag: "reconnect-chosen")
        let model = fixture.model
        defer { model.cancelPairing(); model.stopDiscovery(); fixture.server.stop() }

        model.cancelPairing()
        XCTAssertFalse(model.connected)
        XCTAssertNil(model.lostTV, "Disconnecting is not a lost connection")
        XCTAssertFalse(model.canReconnect)
        // The TV closing its side afterwards must not bring the offer back.
        try await dropTV(fixture)
        XCTAssertFalse(model.canReconnect)
    }

    func testAPrivateSessionNeverOffersReconnect() async throws {
        let fixture = try await startPlayingTV(tag: "reconnect-private")
        let model = fixture.model
        defer { model.cancelPairing(); model.stopDiscovery(); fixture.server.stop() }
        let url = try XCTUnwrap(URL(string: "https://example.org/private.mp4"))
        model.send(.enqueue(url, title: "Private video", isPrivate: true), isPrivate: true)
        XCTAssertTrue(model.hasPrivateSources)

        try await dropTV(fixture)
        XCTAssertNil(model.lostTV)
        XCTAssertFalse(model.canReconnect)
    }

    private typealias RemoteFixture = (model: NativeReceiverModel, server: ReceiverApprovalServer, name: String)

    private func startPlayingTV(tag: String) async throws -> RemoteFixture {
        try await startConnectedConflictModel(tag: tag) { _, _, _ in (ReceiverStatus(phase: "Playing"), nil) }
    }

    /// Ends the connection from the TV's side and waits until discovery has noticed, so a later lookup cannot use a stale result.
    private func dropTV(_ fixture: RemoteFixture) async throws {
        fixture.server.stop()
        try await waitUntil {
            !fixture.model.connected && !fixture.model.destinations.contains { NativeReceiverModel.name($0) == fixture.name }
        }
    }

    /// Starts the same TV again, with the same identity and saved phones.
    private func returnTV(_ fixture: RemoteFixture) async throws {
        fixture.server.start()
        // Waits for the identity too, because a TV can be listed before its TXT record arrives.
        try await waitUntil {
            fixture.server.isListening && fixture.model.destinations.contains {
                NativeReceiverModel.name($0) == fixture.name && NativeReceiverModel.fingerprint($0) != nil
            }
        }
    }

    /// A TV with a real session authority. `reportsQueue` false stands for a version from before item commands.
    private func startRemote(tag: String, reportsQueue: Bool, duration: @escaping () -> Double? = { 120 },
                             authority: @escaping () -> ReceiverSessionAuthority,
                             update: @escaping (ReceiverSessionAuthority) -> Void, record: @escaping (ReceiverCommand) -> Void)
    async throws -> (model: NativeReceiverModel, server: ReceiverApprovalServer, name: String) {
        try await startConnectedConflictModel(tag: tag) { command, controllerID, metadata in
            record(command)
            var state = authority()
            let response = metadata.map {
                state.apply(SessionCommandEnvelope(sessionID: $0.sessionID, expectedRevision: $0.expectedRevision,
                                                   operationID: $0.operationID, controllerID: controllerID, command: command))
            } ?? SessionResponse(snapshot: state.snapshot(), acknowledgedOperationID: nil, outcome: .applied)
            update(state)
            var status = ReceiverStatus(phase: "Playing", position: state.positionSeconds, duration: duration(),
                                        queueCount: state.queue.items.count, currentID: state.currentItemID)
            if reportsQueue {
                status.queue = ReceiverQueueWindow(firstIndex: 0, items: state.queue.items.indices.compactMap { index in
                    state.itemID(at: index).map { ReceiverQueueEntry(id: $0, title: state.queue.items[index].title) }
                })
            }
            return (status, SessionResponseWire(from: response))
        }
    }

    private func authorityWithThreeVideos() throws -> ReceiverSessionAuthority {
        var queue = PlaybackQueue()
        for name in ["a", "b", "c"] {
            let url = try XCTUnwrap(URL(string: "https://example.org/\(name).mp4"))
            queue.enqueue(try MediaCandidate(url: url, pageURL: url, title: name))
        }
        return ReceiverSessionAuthority(queue: queue)
    }

    func testQuickJumpsAndSkipsReachTheTVInOrder() async throws {
        var authority = try authorityWithThreeVideos()
        var recorded: [ReceiverCommand] = []
        let fixture = try await startRemote(tag: "remote", reportsQueue: true, authority: { authority },
                                            update: { authority = $0 }, record: { recorded.append($0) })
        let model = fixture.model
        defer { model.cancelPairing(); model.stopDiscovery(); fixture.server.stop() }
        try await waitUntil { model.status?.supportsItemCommands == true && model.reconciler.authoritativeSnapshot != nil }
        let ids = try XCTUnwrap(model.status?.queue).items.map(\.id)
        XCTAssertEqual(ids.count, 3)

        model.send(.playItem(ids[2]))
        model.send(.playItem(ids[1]))
        try await waitUntil { model.status?.currentID == ids[1] }
        XCTAssertEqual(recorded.filter { $0 != .status }, [.playItem(ids[2]), .playItem(ids[1])])

        model.skip(by: 30)
        model.skip(by: 30)
        XCTAssertEqual(model.seek.displayedPosition, 60)
        try await waitUntil { recorded.contains(.seek(60)) && model.status?.position == 60 }
        XCTAssertTrue(recorded.contains(.seek(30)))

        let sentBefore = recorded.count
        model.seekDragChanged(isDragging: true)
        for position in [25.0, 20, 15] { model.changeSeek(to: position) }
        XCTAssertEqual(model.seek.displayedPosition, 15)
        model.seekDragChanged(isDragging: false)
        try await waitUntil { model.status?.position == 15 }
        XCTAssertEqual(recorded.dropFirst(sentBefore).filter { $0 != .status }, [.seek(15)], "A drag is sent once, when it ends")

        // VoiceOver changes the value with no drag around it.
        model.changeSeek(to: 45)
        try await waitUntil { model.status?.position == 45 }

        model.seekDragChanged(isDragging: true)
        model.changeSeek(to: 100)
        model.send(.playItem(ids[2]))
        try await waitUntil { model.status?.currentID == ids[2] }
        XCTAssertEqual(model.seek.displayedPosition, model.status?.position, "A drag belongs to the video it was made on")

        let sentBeforeRelease = recorded.count
        model.changeSeek(to: 110)
        XCTAssertEqual(model.seek.displayedPosition, model.status?.position, "The finger is still down from the last video")
        model.seekDragChanged(isDragging: false)
        model.send(.removeItem(ids[0]))
        try await waitUntil { model.status?.queueCount == 2 }
        XCTAssertEqual(model.status?.currentID, ids[2])
        XCTAssertEqual(recorded.dropFirst(sentBeforeRelease).filter { $0 != .status }, [.removeItem(ids[0])],
                       "A drag that began on another video sends nothing")
    }

    func testATVWithoutAQueueListNeverReceivesTheNewCommands() async throws {
        var authority = try authorityWithThreeVideos()
        var recorded: [ReceiverCommand] = []
        let fixture = try await startRemote(tag: "older-tv", reportsQueue: false, authority: { authority },
                                            update: { authority = $0 }, record: { recorded.append($0) })
        let model = fixture.model
        defer { model.cancelPairing(); model.stopDiscovery(); fixture.server.stop() }
        try await waitUntil { model.status != nil && model.reconciler.authoritativeSnapshot != nil }
        XCTAssertEqual(model.status?.supportsItemCommands, false)

        let id = try XCTUnwrap(authority.itemID(at: 1))
        for command in [ReceiverCommand.playItem(id), .removeItem(id), .selectSubtitle(0, itemID: id)] { model.send(command) }
        model.send(.next)
        try await waitUntil { recorded.contains(.next) }
        XCTAssertEqual(recorded.filter { $0 != .status }, [.next])
        XCTAssertTrue(model.connected)
    }

    func testALiveStreamHasNoClockAndCannotBeSkipped() async throws {
        var duration: Double? = 120
        var authority = try authorityWithThreeVideos()
        var recorded: [ReceiverCommand] = []
        let fixture = try await startRemote(tag: "live", reportsQueue: true, duration: { duration }, authority: { authority },
                                            update: { authority = $0 }, record: { recorded.append($0) })
        let model = fixture.model
        defer { model.cancelPairing(); model.stopDiscovery(); fixture.server.stop() }
        try await waitUntil { model.status?.duration == 120 && model.reconciler.authoritativeSnapshot != nil }

        let scene = try XCTUnwrap(UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }.first)
        let window = UIWindow(windowScene: scene)
        window.frame = CGRect(x: 0, y: 0, width: 375, height: 1_900)
        window.rootViewController = UIHostingController(rootView: NativeReceiverView(candidate: nil, model: model, onClose: {}))
        window.isHidden = false
        defer { window.isHidden = true }
        try await waitUntil { self.firstView(UISlider.self, in: window) != nil }

        model.seekDragChanged(isDragging: true)
        model.changeSeek(to: 100)
        duration = nil
        model.send(.play)
        try await waitUntil { model.status?.duration == nil && self.firstView(UISlider.self, in: window) == nil }
        XCTAssertTrue(model.connected)
        XCTAssertNotNil(firstView(UIScrollView.self, in: window), "Only the clock goes away")
        try await waitUntil { recorded.contains(.seek(100)) }
        model.changeSeek(to: 45)
        model.skip(by: 30)
        model.send(.pause)
        try await waitUntil { recorded.contains(.pause) }

        // A slider cannot be drawn for a length below zero, and trying to would end the app.
        duration = -5
        model.send(.next)
        try await waitUntil { model.status?.duration == -5 }
        window.layoutIfNeeded()
        XCTAssertNil(firstView(UISlider.self, in: window))
        model.skip(by: 30)
        model.send(.play)
        try await waitUntil { recorded.last { $0 != .status } == .play }
        XCTAssertEqual(recorded.filter { $0 != .status }, [.play, .seek(100), .seek(45), .pause, .next, .play],
                       "The drag ends with its slider, and a live stream cannot be skipped")
    }

    /// Attaches pictures of the whole remote, for review of the layouts no other test shows.
    func testRemoteLayoutsAtTheLargestTextInDarkModeAndInTheColumn() async throws {
        let long = "A very long title that must wrap without pushing any control off the row or hiding the clock"
        let entries = ["🎬🍿 Émoji title", long, "عنوان طويل من اليمين إلى اليسار"].map { ReceiverQueueEntry(id: UUID(), title: $0) }
        var status = ReceiverStatus(phase: "Playing", position: 1_325, duration: 5_400, queueCount: 40,
                                    currentTitle: long, currentID: entries[1].id)
        status.queue = ReceiverQueueWindow(firstIndex: 12, items: entries)
        status.subtitles = [ReceiverSubtitleLabel(label: "English", language: "en"), ReceiverSubtitleLabel(label: "Spanish", language: "es")]
        status.selectedSubtitle = 1
        let authority = ReceiverSessionAuthority()
        let fixture = try await startConnectedConflictModel(tag: "layouts") { [status] _, _, _ in
            (status, SessionResponseWire(from: SessionResponse(snapshot: authority.snapshot(), acknowledgedOperationID: nil, outcome: .applied)))
        }
        let model = fixture.model
        defer { model.cancelPairing(); model.stopDiscovery(); fixture.server.stop() }
        try await waitUntil { model.status?.queue?.items.count == 3 }

        let scene = try XCTUnwrap(UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }.first)
        let url = try XCTUnwrap(URL(string: "https://example.org/selected.mp4"))
        let candidate = try MediaCandidate(url: url, pageURL: url, title: "Selected video")
        for (name, width, height, style, text) in [
            ("375 pt, light", 375.0, 1_900.0, UIUserInterfaceStyle.light, DynamicTypeSize.large),
            ("375 pt, dark", 375, 1_900, .dark, .large),
            ("375 pt, largest text", 375, 1_900, .light, .accessibility5),
            ("360 pt iPad column", 360, 1_900, .light, .large),
            ("375 pt, older TV", 375, 1_900, .light, .large)
        ] {
            if name.hasSuffix("older TV") {
                model.status?.queue = nil
                model.status?.subtitles = nil
            }
            let window = UIWindow(windowScene: scene)
            window.frame = CGRect(x: 0, y: 0, width: width, height: height)
            window.overrideUserInterfaceStyle = style
            window.rootViewController = UIHostingController(
                rootView: NativeReceiverView(candidate: candidate, model: model, onClose: {}).dynamicTypeSize(text))
            window.isHidden = false
            try await Task.sleep(for: .seconds(1))
            window.layoutIfNeeded()
            let format = UIGraphicsImageRendererFormat()
            format.scale = 2
            let list = try XCTUnwrap(firstView(UIScrollView.self, in: window))
            // The largest text needs more than one page. A taller window would not draw.
            for page in 1...6 {
                let image = UIGraphicsImageRenderer(bounds: window.bounds, format: format).image { _ in
                    XCTAssertTrue(window.drawHierarchy(in: window.bounds, afterScreenUpdates: true), name)
                }
                let attachment = XCTAttachment(image: image)
                attachment.name = "TV remote, \(name), page \(page)"
                attachment.lifetime = .keepAlways
                add(attachment)
                let end = list.contentSize.height + list.adjustedContentInset.bottom - list.bounds.height
                if list.contentOffset.y >= end - 1 { break }
                XCTAssertLessThan(page, 6, "\(name): the pictures must reach the end of the remote")
                list.contentOffset.y = min(end, list.contentOffset.y + list.bounds.height * 0.8)
                try await Task.sleep(for: .milliseconds(500))
            }
            window.isHidden = true
        }
    }

    /// Skips hidden views, because a list keeps the cells of removed rows for reuse.
    private func firstView<Found: UIView>(_ type: Found.Type, in view: UIView) -> Found? {
        if view.isHidden { return nil }
        return (view as? Found) ?? view.subviews.lazy.compactMap { self.firstView(type, in: $0) }.first
    }

    private func startConnectedConflictModel(
        tag: String,
        onSessionCommand: @escaping (ReceiverCommand, ControllerID, SessionCommandMetadata?) -> (ReceiverStatus, SessionResponseWire?)?
    ) async throws -> (model: NativeReceiverModel, server: ReceiverApprovalServer, name: String) {
        let tvIdentity = try DeviceIdentity.ephemeral(commonName: "OpenScreen Test TV")
        let phoneIdentity = try DeviceIdentity.ephemeral(commonName: "OpenScreen Test Phone")
        let tvTrust = try DeviceTrustStore(namespace: "org.openscreen.tests.model.\(tag).tv-trust", inMemory: true)
        let phoneTrust = try DeviceTrustStore(namespace: "org.openscreen.tests.model.\(tag).phone-trust", inMemory: true)
        let name = "OpenScreen \(tag) \(UUID().uuidString)"
        let server = ReceiverApprovalServer(identity: tvIdentity, trustStore: tvTrust, displayName: name)
        server.onSessionCommand = onSessionCommand
        let model = NativeReceiverModel(
            identityNamespace: "org.openscreen.tests.model.\(tag).phone",
            trustNamespace: "org.openscreen.tests.model.\(tag).phone-trust",
            inMemoryTrust: true,
            trustStore: phoneTrust,
            identity: phoneIdentity
        )
        server.start()
        try await waitUntil { server.isListening }
        model.search()
        try await waitUntil { model.destinations.contains { NativeReceiverModel.name($0) == name } }
        model.connect(to: try XCTUnwrap(model.destinations.first { NativeReceiverModel.name($0) == name }))
        try await waitUntil { server.pending != nil && model.awaitingApproval }
        server.approvePending(requestID: try XCTUnwrap(server.pending).id)
        try await waitUntil { model.connected }
        return (model, server, name)
    }

    private func waitUntil(
        file: StaticString = #filePath,
        line: UInt = #line,
        _ condition: () -> Bool
    ) async throws {
        for _ in 0..<150 {
            if condition() { return }
            try await Task.sleep(for: .milliseconds(100))
        }
        XCTFail("Actual Bonjour/TLS sender fixture did not reach expected state", file: file, line: line)
        throw NSError(domain: "ReceiverModelFixtureTimeout", code: 1)
    }
}
