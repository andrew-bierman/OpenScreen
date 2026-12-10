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
}
