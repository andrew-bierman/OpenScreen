import Foundation
import Observation
import Security

struct TrustedDevice: Identifiable, Codable, Equatable, Sendable {
    let fingerprint: String
    var name: String
    let approvedAt: Date
    var id: String { fingerprint }

    static func isValidFingerprint(_ value: String) -> Bool {
        value.utf8.count == 64 && value.utf8.allSatisfy { (48...57).contains($0) || (97...102).contains($0) }
    }

    static func isValidName(_ value: String) -> Bool {
        !value.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty && value.utf8.count <= 64 &&
        value.unicodeScalars.allSatisfy { !CharacterSet.controlCharacters.contains($0) }
    }
}

enum DeviceTrustError: Error, LocalizedError {
    case invalidNamespace, invalidRecord, capacityReached, keychain(OSStatus), invalidIdentity

    var errorDescription: String? {
        switch self {
        case .invalidNamespace, .invalidRecord: "Device pairing information is invalid."
        case .capacityReached: "Eight devices are remembered. Remove one before pairing another."
        case .keychain: "Device pairing could not be saved securely. Try again."
        case .invalidIdentity: "The secure device identity could not be loaded."
        }
    }
}

enum DeviceKeychain {
    static func service(namespace: String) throws -> String {
        guard !namespace.isEmpty, namespace.utf8.count <= 128,
              namespace.utf8.allSatisfy({ (48...57).contains($0) || (65...90).contains($0) ||
                  (97...122).contains($0) || $0 == 45 || $0 == 46 }) else {
            throw DeviceTrustError.invalidNamespace
        }
        return "app.openscreen.device.\(namespace)"
    }

    static func read(_ query: [String: Any]) throws -> Data? {
        var query = query
        query[kSecReturnData as String] = true
        query[kSecMatchLimit as String] = kSecMatchLimitOne
        var result: CFTypeRef?
        let status = SecItemCopyMatching(query as CFDictionary, &result)
        if status == errSecItemNotFound { return nil }
        guard status == errSecSuccess else { throw DeviceTrustError.keychain(status) }
        guard let data = result as? Data else { throw DeviceTrustError.invalidRecord }
        return data
    }

    static func write(_ data: Data, query: [String: Any]) throws {
        let status = SecItemUpdate(query as CFDictionary, [kSecValueData as String: data] as CFDictionary)
        if status == errSecSuccess { return }
        guard status == errSecItemNotFound else { throw DeviceTrustError.keychain(status) }
        var item = query
        item[kSecValueData as String] = data
        item[kSecAttrAccessible as String] = kSecAttrAccessibleAfterFirstUnlockThisDeviceOnly
        let added = SecItemAdd(item as CFDictionary, nil)
        guard added == errSecSuccess else { throw DeviceTrustError.keychain(added) }
    }

    static func trustedPeersQuery(service: String) -> [String: Any] {
        [kSecClass as String: kSecClassGenericPassword,
         kSecAttrService as String: service,
         kSecAttrAccount as String: "trusted-peers-v2",
         kSecAttrSynchronizable as String: false]
    }
}

private enum DeviceTrustJSON {
    private static let encoderLock = NSLock()
    private static let encoder = JSONEncoder()
    private static let decoderLock = NSLock()
    private static let decoder = JSONDecoder()

    static func encode(_ records: [TrustedDevice]) throws -> Data {
        try encoderLock.withLock { try encoder.encode(records) }
    }

    static func decode(_ data: Data) throws -> [TrustedDevice] {
        try decoderLock.withLock { try decoder.decode([TrustedDevice].self, from: data) }
    }
}

typealias DeviceTrustKeychainWriter = @Sendable (Data, String) throws -> Void

@MainActor @Observable
final class DeviceTrustStore {
    private(set) var records: [TrustedDevice]
    @ObservationIgnored private var fingerprintIndex: Set<String>
    private let service: String
    private let query: [String: Any]
    private let inMemory: Bool
    private let keychainWriter: DeviceTrustKeychainWriter
    private var persistenceWriter: ((Data) throws -> Void)?
    private let writeQueue = DispatchQueue(label: "app.openscreen.device-trust.keychain-writes")
    private var revision = 0

    init(namespace: String, inMemory: Bool = false,
         keychainWriter: @escaping DeviceTrustKeychainWriter = { data, service in
             try DeviceKeychain.write(data, query: DeviceKeychain.trustedPeersQuery(service: service))
         }) throws {
        let service = try DeviceKeychain.service(namespace: namespace)
        self.service = service
        query = DeviceKeychain.trustedPeersQuery(service: service)
        self.inMemory = inMemory
        self.keychainWriter = keychainWriter
        let loaded = inMemory ? [] : try Self.decodeRecords(DeviceKeychain.read(query))
        records = loaded
        fingerprintIndex = Set(loaded.map(\.fingerprint))
    }

    /// Builds a store from records already read and validated off the main actor via `loadRecords`.
    init(namespace: String, preloadedRecords: [TrustedDevice], inMemory: Bool = false,
         keychainWriter: @escaping DeviceTrustKeychainWriter = { data, service in
             try DeviceKeychain.write(data, query: DeviceKeychain.trustedPeersQuery(service: service))
         }) throws {
        let service = try DeviceKeychain.service(namespace: namespace)
        self.service = service
        query = DeviceKeychain.trustedPeersQuery(service: service)
        self.inMemory = inMemory
        self.keychainWriter = keychainWriter
        records = preloadedRecords
        fingerprintIndex = Set(preloadedRecords.map(\.fingerprint))
    }

    /// Reads and validates persisted trust off the main actor so app launch never blocks on Keychain I/O.
    nonisolated static func loadRecords(namespace: String, inMemory: Bool) throws -> [TrustedDevice] {
        if inMemory { return [] }
        let service = try DeviceKeychain.service(namespace: namespace)
        return try decodeRecords(DeviceKeychain.read(DeviceKeychain.trustedPeersQuery(service: service)))
    }

    nonisolated private static func decodeRecords(_ data: Data?) throws -> [TrustedDevice] {
        guard let data else { return [] }
        let decoded: [TrustedDevice]
        do { decoded = try DeviceTrustJSON.decode(data) }
        catch { throw DeviceTrustError.invalidRecord }
        guard decoded.count <= 8, Set(decoded.map(\.fingerprint)).count == decoded.count,
              decoded.allSatisfy({ TrustedDevice.isValidFingerprint($0.fingerprint) &&
                  TrustedDevice.isValidName($0.name) && $0.approvedAt.timeIntervalSince1970.isFinite }) else {
            throw DeviceTrustError.invalidRecord
        }
        return decoded
    }

    // Synthetic persistence seam: initialization never reads the Keychain.
    convenience init(namespace: String, persistenceWriter: @escaping (Data) throws -> Void) throws {
        try self.init(namespace: namespace, inMemory: true)
        self.persistenceWriter = persistenceWriter
    }

    func contains(fingerprint: String) -> Bool {
        fingerprintIndex.contains(fingerprint)
    }

    private func setRecords(_ updated: [TrustedDevice]) {
        records = updated
        fingerprintIndex = Set(updated.map(\.fingerprint))
    }

    private func recordsAfterRemembering(fingerprint: String, name: String) throws -> [TrustedDevice] {
        guard TrustedDevice.isValidFingerprint(fingerprint), TrustedDevice.isValidName(name) else {
            throw DeviceTrustError.invalidRecord
        }
        var updated = records
        if let index = updated.firstIndex(where: { $0.fingerprint == fingerprint }) {
            updated[index].name = name
        } else {
            guard updated.count < 8 else { throw DeviceTrustError.capacityReached }
            updated.append(TrustedDevice(fingerprint: fingerprint, name: name, approvedAt: Date()))
        }
        return updated
    }

    func remember(fingerprint: String, name: String) throws {
        try persist(try recordsAfterRemembering(fingerprint: fingerprint, name: name))
    }

    /// Keeps Keychain writes off the main thread for the connection-approval path. Writes are
    /// serialized in call order on `writeQueue`, so a later `forget` cannot be overwritten by an
    /// in-flight approval write.
    func rememberAsync(fingerprint: String, name: String) async throws {
        let updated = try recordsAfterRemembering(fingerprint: fingerprint, name: name)
        let data = try DeviceTrustJSON.encode(updated)
        revision += 1
        let token = revision
        if let persistenceWriter {
            try persistenceWriter(data)
            setRecords(updated)
            return
        }
        if !inMemory {
            let writer = keychainWriter
            let service = service
            let queue = writeQueue
            try await withCheckedThrowingContinuation { (continuation: CheckedContinuation<Void, Error>) in
                queue.async {
                    do {
                        try writer(data, service)
                        continuation.resume()
                    } catch {
                        continuation.resume(throwing: error)
                    }
                }
            }
            // A newer mutation may have run while this write was in flight; never resurrect
            // records that were forgotten or changed in the meantime.
            guard revision == token else { return }
        }
        setRecords(updated)
    }

    func forget(fingerprint: String) throws {
        guard TrustedDevice.isValidFingerprint(fingerprint) else { throw DeviceTrustError.invalidRecord }
        try persist(records.filter { $0.fingerprint != fingerprint })
    }

    func forgetAll() throws { try persist([]) }

    private func persist(_ updated: [TrustedDevice]) throws {
        let data = try DeviceTrustJSON.encode(updated)
        revision += 1
        if let persistenceWriter {
            try persistenceWriter(data)
        } else if !inMemory {
            let writer = keychainWriter
            let service = service
            try writeQueue.sync { try writer(data, service) }
        }
        setRecords(updated)
    }
}
