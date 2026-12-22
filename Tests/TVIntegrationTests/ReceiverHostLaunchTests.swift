import XCTest
import CastCore
@testable import OpenScreenTV

private final class WorkGate: @unchecked Sendable {
    private let semaphore = DispatchSemaphore(value: 0)

    func wait(timeout: TimeInterval = 5) {
        _ = semaphore.wait(timeout: .now() + timeout)
    }

    func open() { semaphore.signal() }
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
final class ReceiverHostLaunchTests: XCTestCase {
    func testStartPreparesIdentityOffMainActorWithoutBlockingUI() async throws {
        let gate = WorkGate()
        let probe = MainActorWorkProbe()
        let host = ReceiverHost(
            identityLoader: { _ in
                probe.beginWork()
                gate.wait()
                probe.endWork()
                return try DeviceIdentity.ephemeral(commonName: "OpenScreen Test TV")
            },
            trustRecordsLoader: { _ in [] }
        )
        var opened = false
        defer {
            if !opened { gate.open() }
            host.revoke()
        }
        let clock = ContinuousClock()
        let started = clock.now
        host.start()
        let elapsed = started.duration(to: clock.now)
        XCTAssertLessThan(elapsed, .seconds(1), "start() must return immediately while the TV identity is prepared")
        try await waitUntil { probe.snapshot.started }
        Task { @MainActor in probe.ping() }
        try await waitUntil { probe.snapshot.didPing }
        let snapshot = probe.snapshot
        XCTAssertFalse(snapshot.ranOnMainThread, "TV identity preparation must run off the main actor")
        XCTAssertTrue(snapshot.pingedWhileRunning, "The TV main actor must stay responsive while its identity is prepared")
        gate.open()
        opened = true
        try await waitUntil { host.approvalServer != nil }
        XCTAssertEqual(host.approvalServer?.pending, nil)
    }

    private func waitUntil(_ condition: () -> Bool) async throws {
        for _ in 0..<100 {
            if condition() { return }
            try await Task.sleep(for: .milliseconds(50))
        }
        XCTFail("TV receiver host fixture did not reach expected state")
        throw NSError(domain: "ReceiverHostLaunchFixtureTimeout", code: 1)
    }
}
