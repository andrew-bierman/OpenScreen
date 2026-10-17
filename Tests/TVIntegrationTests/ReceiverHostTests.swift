import XCTest
import AVFoundation
import Network
import CastCore
@testable import OpenScreenTV

@MainActor
final class ReceiverHostTests: XCTestCase {
    private func source(_ name: String) throws -> URL {
        // Reserved loopback discard port: no external media or personal infrastructure.
        try XCTUnwrap(URL(string: "http://127.0.0.1:9/\(name).mp4"))
    }
    func testRevocationClosesAuthenticatedConnection() async throws {
        let host = ReceiverHost()
        host.start()
        defer { host.revoke() }
        for _ in 0..<150 where host.listeningPort == nil { try await Task.sleep(for: .milliseconds(20)) }
        let port = try XCTUnwrap(host.listeningPort, host.message)
        XCTAssertNotEqual(port, .any, "Port zero is not a listening endpoint")
        let key = try XCTUnwrap(PairingSecret.decode(host.code))
        let connected = expectation(description: "Authenticated host connection")
        let disconnected = expectation(description: "Host revocation closes client")
        let channel = SecureReceiverChannel(connection: NWConnection(host: "127.0.0.1", port: port, using: SecureReceiverChannel.parameters(key: key)))
        channel.onState = { state in
            if state == "Connected" { connected.fulfill() }
            if state.hasPrefix("Disconnected") { disconnected.fulfill() }
        }
        channel.start()
        defer { channel.cancel() }
        await fulfillment(of: [connected], timeout: 5)
        host.revoke()
        await fulfillment(of: [disconnected], timeout: 5)
    }
    func testExpiryPreservesCurrentItemAndQueue() throws {
        let host = ReceiverHost()
        host.start()
        defer { host.revoke() }
        host.execute(.load(try source("first"), title: "First"))
        host.execute(.enqueue(try source("second"), title: "Second"))
        let item = try XCTUnwrap(host.player.currentItem)
        let before = host.status()
        host.expirePairingCode()
        XCTAssertTrue(host.code.isEmpty)
        XCTAssertTrue(host.player.currentItem === item)
        XCTAssertEqual(host.status().queueCount, 2)
        XCTAssertEqual(host.status().currentID, before.currentID)
        host.execute(.next)
        XCTAssertEqual(host.status().currentTitle, "Second")
    }
    func testRevocationStopsPlaybackButRetainsQueueForExplicitRetry() throws {
        let host = ReceiverHost()
        host.start()
        host.execute(.load(try source("first"), title: "First"))
        let before = host.status()
        host.revoke()
        XCTAssertTrue(host.code.isEmpty)
        XCTAssertNil(host.player.currentItem)
        XCTAssertEqual(host.status().queueCount, 1)
        XCTAssertEqual(host.status().currentID, before.currentID)
    }
    func testEndNotificationAdvancesOnceAndStaleEndCannotSkip() async throws {
        let host = ReceiverHost()
        host.observeEnd()
        defer { host.revoke() }
        host.execute(.load(try source("first"), title: "First"))
        host.execute(.enqueue(try source("second"), title: "Second"))
        host.execute(.enqueue(try source("third"), title: "Third"))
        let first = try XCTUnwrap(host.player.currentItem)
        NotificationCenter.default.post(name: .AVPlayerItemDidPlayToEndTime, object: first)
        try await Task.sleep(for: .milliseconds(30))
        XCTAssertEqual(host.status().currentTitle, "Second")
        NotificationCenter.default.post(name: .AVPlayerItemDidPlayToEndTime, object: first)
        try await Task.sleep(for: .milliseconds(30))
        XCTAssertEqual(host.status().currentTitle, "Second")
        XCTAssertEqual(host.status().queueCount, 3)
    }
    func testRetryPreservesIdentityAndRemovalChangesCurrentItem() throws {
        let host = ReceiverHost()
        defer { host.revoke() }
        host.execute(.load(try source("first"), title: "First"))
        host.execute(.enqueue(try source("second"), title: "Second"))
        let firstID = host.status().currentID
        host.execute(.retryCurrent)
        XCTAssertEqual(host.status().currentID, firstID)
        XCTAssertEqual(host.status().queueCount, 2)
        host.execute(.removeCurrent)
        XCTAssertEqual(host.status().currentTitle, "Second")
        XCTAssertEqual(host.status().queueCount, 1)
    }
}
