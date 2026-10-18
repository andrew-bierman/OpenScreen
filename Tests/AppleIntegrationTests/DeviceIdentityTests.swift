import XCTest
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
