import XCTest
import Security
@testable import OpenScreen

@MainActor
final class DeviceIdentityTests: XCTestCase {
    func testTrustRequiresCanonicalCertificateFingerprintsAndBoundedNames() throws {
        let store = try DeviceTrustStore(namespace: "tests.trust-validation", inMemory: true)
        let fingerprint = String(repeating: "a", count: 64)
        for invalid in ["", String(repeating: "a", count: 63), String(repeating: "A", count: 64),
                        String(repeating: "g", count: 64)] {
            XCTAssertThrowsError(try store.remember(fingerprint: invalid, name: "Phone"))
        }
        for invalid in ["", "   ", "Phone\nOther", "Phone\u{0}", String(repeating: "é", count: 33)] {
            XCTAssertThrowsError(try store.remember(fingerprint: fingerprint, name: invalid))
        }
        XCTAssertTrue(store.records.isEmpty)
        try store.remember(fingerprint: fingerprint, name: String(repeating: "é", count: 32))
        XCTAssertTrue(store.contains(fingerprint: fingerprint))
    }

    func testCapacityDoesNotEvictOrMutateTrustAndExistingPeerCanBeRenamed() throws {
        let store = try DeviceTrustStore(namespace: "tests.trust-capacity", inMemory: true)
        let fingerprints = (0..<9).map { String(format: "%064x", $0) }
        for fingerprint in fingerprints.prefix(8) { try store.remember(fingerprint: fingerprint, name: "Phone") }
        let original = store.records
        XCTAssertThrowsError(try store.remember(fingerprint: fingerprints[8], name: "Ninth phone"))
        XCTAssertEqual(store.records, original)
        try store.remember(fingerprint: fingerprints[0], name: "Renamed phone")
        XCTAssertEqual(store.records.count, 8)
        XCTAssertEqual(store.records[0].approvedAt, original[0].approvedAt)
        XCTAssertEqual(store.records[0].name, "Renamed phone")
        try store.forget(fingerprint: fingerprints[0])
        XCTAssertFalse(store.contains(fingerprint: fingerprints[0]))
        try store.remember(fingerprint: fingerprints[8], name: "New phone")
        XCTAssertEqual(store.records.count, 8)
        try store.forgetAll()
        XCTAssertTrue(store.records.isEmpty)
    }

    #if QUALIFICATION_SYNTHETIC_PERSISTENCE
    func testPersistenceFailurePreservesTrustAndPreventsApproval() throws {
        XCTAssertEqual(ProcessInfo.processInfo.environment["OPENSCREEN_SYNTHETIC_PERSISTENCE"], "1")
        XCTAssertTrue(OpenScreenApp.syntheticHostInitialized, "Must run inside the inert qualification host")
        var savedData: Data?
        var writeAttempts = 0
        var shouldFail = false
        let store = try DeviceTrustStore(namespace: "tests.synthetic-write-failure", persistenceWriter: { data in
            writeAttempts += 1
            if shouldFail { throw DeviceTrustError.keychain(errSecNotAvailable) }
            savedData = data
        })
        let existing = String(repeating: "a", count: 64)
        let newcomer = String(repeating: "b", count: 64)
        try store.remember(fingerprint: existing, name: "Existing phone")
        let originalRecords = store.records
        let originalData = try XCTUnwrap(savedData)
        shouldFail = true
        var authorizationCount = 0
        let request = PendingApproval(id: UUID(), name: "New phone", fingerprint: newcomer)
        XCTAssertThrowsError(try ReceiverApprovalServer.persistApproval(request, in: store) {
            authorizationCount += 1
        }) { error in
            guard case DeviceTrustError.keychain(let status) = error else {
                return XCTFail("Expected injected Keychain failure, got \(error)")
            }
            XCTAssertEqual(status, errSecNotAvailable)
        }
        XCTAssertEqual(writeAttempts, 2)
        XCTAssertEqual(authorizationCount, 0)
        XCTAssertFalse(store.contains(fingerprint: newcomer))
        XCTAssertEqual(store.records, originalRecords)
        XCTAssertEqual(savedData, originalData)

        // Failed renames and removals must also leave existing trust intact.
        XCTAssertThrowsError(try store.remember(fingerprint: existing, name: "Renamed phone"))
        XCTAssertThrowsError(try store.forget(fingerprint: existing))
        XCTAssertThrowsError(try store.forgetAll())
        XCTAssertEqual(writeAttempts, 5)
        XCTAssertEqual(store.records, originalRecords)
        XCTAssertEqual(savedData, originalData)

        // Positive control: authorization runs only after the synthetic write commits.
        shouldFail = false
        try ReceiverApprovalServer.persistApproval(request, in: store) {
            authorizationCount += 1
            XCTAssertTrue(store.contains(fingerprint: newcomer))
            XCTAssertEqual(try? JSONDecoder().decode([TrustedDevice].self, from: savedData ?? Data()), store.records)
        }
        XCTAssertEqual(writeAttempts, 6)
        XCTAssertEqual(authorizationCount, 1)
        XCTAssertEqual(store.records.count, 2)
    }

    #endif

    func testInMemoryStoresStayIsolatedAndInvalidNamespacesFailClosed() throws {
        for invalid in ["", "../other", "shared namespace", String(repeating: "x", count: 129)] {
            XCTAssertThrowsError(try DeviceTrustStore(namespace: invalid, inMemory: true))
        }
        let first = try DeviceTrustStore(namespace: "tests.isolation", inMemory: true)
        let second = try DeviceTrustStore(namespace: "tests.isolation", inMemory: true)
        try first.remember(fingerprint: String(repeating: "b", count: 64), name: "Phone")
        XCTAssertTrue(second.records.isEmpty)
    }

    func testSHA256HexMatchesCanonicalLowercaseDigest() {
        // SHA-256("") and SHA-256("abc") NIST vectors
        XCTAssertEqual(
            DeviceIdentity.sha256Hex(Data()),
            "e3b0c44298fc1c149afbf4c8996fb92427ae41e4649b934ca495991b7852b855"
        )
        XCTAssertEqual(
            DeviceIdentity.sha256Hex(Data("abc".utf8)),
            "ba7816bf8f01cfea414140de5dae2223b00361a396177a9cb410ff61f20015ad"
        )
    }

    func testReceiverStatusShortenedAndWireFramingPreserveBoundaries() throws {
        let short = "Short title"
        XCTAssertEqual(ReceiverStatus.shortened(short), short)

        let exact80 = String(repeating: "a", count: 80)
        XCTAssertEqual(ReceiverStatus.shortened(exact80), exact80)

        let over80 = String(repeating: "b", count: 95)
        let shortened = ReceiverStatus.shortened(over80)
        XCTAssertEqual(shortened.count, 80)
        XCTAssertTrue(shortened.hasSuffix("…"))

        let emoji80 = String(repeating: "🎬", count: 80)
        XCTAssertEqual(ReceiverStatus.shortened(emoji80), emoji80)
        let emoji81 = String(repeating: "🎬", count: 81)
        let shortenedEmoji = ReceiverStatus.shortened(emoji81)
        XCTAssertEqual(shortenedEmoji.count, 80)
        XCTAssertLessThanOrEqual(shortenedEmoji.utf8.count, 320)
        XCTAssertTrue(shortenedEmoji.hasSuffix("…"))

        // Zalgo grapheme cluster (>317 UTF-8 bytes in a single Character) must cap below 320 bytes.
        let zalgo = "a" + "e" + String(repeating: "\u{0301}", count: 200)
        let shortenedZalgo = ReceiverStatus.shortened(zalgo)
        XCTAssertEqual(shortenedZalgo, "a…")
        XCTAssertLessThanOrEqual(shortenedZalgo.utf8.count, 320)

        // Sliced Data header verifies ReceiverWire.length handles non-zero startIndex safely.
        let packet = ReceiverPacket(status: ReceiverStatus(phase: "Playing", position: 42, duration: 120, currentTitle: short))
        let encoded = try ReceiverWire.encode(packet)
        let padded = Data([0xAA, 0xBB]) + encoded
        let slicedHeader = padded[2..<6]
        let payloadLength = try XCTUnwrap(ReceiverWire.length(slicedHeader))
        XCTAssertEqual(payloadLength, encoded.count - 4)
        let decoded = try XCTUnwrap(ReceiverWire.decodePacket(Data(encoded.dropFirst(4))))
        XCTAssertEqual(decoded.status?.currentTitle, short)
        XCTAssertEqual(decoded.status?.position, 42)
    }

    func testTVNowPlayingSectionActivePhaseAndSpokenFormatting() {
        XCTAssertTrue(TVNowPlayingSection.isActive(status: ReceiverStatus(phase: "Playing")))
        XCTAssertTrue(TVNowPlayingSection.isActive(status: ReceiverStatus(phase: "Loading")))
        XCTAssertTrue(TVNowPlayingSection.isActive(status: ReceiverStatus(phase: "Buffering")))
        XCTAssertFalse(TVNowPlayingSection.isActive(status: ReceiverStatus(phase: "Paused")))
        XCTAssertFalse(TVNowPlayingSection.isActive(status: ReceiverStatus(phase: "Idle")))

        let pausedTile = ReceiverTileStatus(id: UUID(), title: "Cam 1", phase: "Paused", message: nil, hasAudio: true)
        let playingTile = ReceiverTileStatus(id: UUID(), title: "Cam 2", phase: "Playing", message: nil, hasAudio: false)
        XCTAssertFalse(TVNowPlayingSection.isActive(status: ReceiverStatus(phase: "Multiview", tiles: [pausedTile])))
        XCTAssertTrue(TVNowPlayingSection.isActive(status: ReceiverStatus(phase: "Multiview", tiles: [pausedTile, playingTile])))

        XCTAssertEqual(TVNowPlayingSection.spoken(0), "0 seconds")
        XCTAssertEqual(TVNowPlayingSection.spoken(.nan), "0 seconds")
        XCTAssertEqual(TVNowPlayingSection.spoken(1), "1 second")
        XCTAssertEqual(TVNowPlayingSection.spoken(60), "1 minute")
        XCTAssertEqual(TVNowPlayingSection.spoken(61), "1 minute, 1 second")
        XCTAssertEqual(TVNowPlayingSection.spoken(3665), "1 hour, 1 minute, 5 seconds")
    }
}
