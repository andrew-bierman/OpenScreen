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
}

@MainActor @Observable
final class DeviceTrustStore {
    private(set) var records: [TrustedDevice]
    private let query: [String: Any]
    private let inMemory: Bool
    private var persistenceWriter: ((Data) throws -> Void)?

    init(namespace: String, inMemory: Bool = false) throws {
        let service = try DeviceKeychain.service(namespace: namespace)
        query = [kSecClass as String: kSecClassGenericPassword,
                 kSecAttrService as String: service,
                 kSecAttrAccount as String: "trusted-peers-v2",
                 kSecAttrSynchronizable as String: false]
        self.inMemory = inMemory
        if !inMemory, let data = try DeviceKeychain.read(query) {
            let decoded: [TrustedDevice]
            do { decoded = try JSONDecoder().decode([TrustedDevice].self, from: data) }
            catch { throw DeviceTrustError.invalidRecord }
            guard decoded.count <= 8, Set(decoded.map(\.fingerprint)).count == decoded.count,
                  decoded.allSatisfy({ TrustedDevice.isValidFingerprint($0.fingerprint) &&
                      TrustedDevice.isValidName($0.name) && $0.approvedAt.timeIntervalSince1970.isFinite }) else {
                throw DeviceTrustError.invalidRecord
            }
            records = decoded
        } else { records = [] }
    }

    // Synthetic persistence seam: initialization never reads the Keychain.
    convenience init(namespace: String, persistenceWriter: @escaping (Data) throws -> Void) throws {
        try self.init(namespace: namespace, inMemory: true)
        self.persistenceWriter = persistenceWriter
    }

    func contains(fingerprint: String) -> Bool {
        records.contains { $0.fingerprint == fingerprint }
    }

    func remember(fingerprint: String, name: String) throws {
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
        try persist(updated)
    }

    func forget(fingerprint: String) throws {
        guard TrustedDevice.isValidFingerprint(fingerprint) else { throw DeviceTrustError.invalidRecord }
        try persist(records.filter { $0.fingerprint != fingerprint })
    }

    func forgetAll() throws { try persist([]) }

    private func persist(_ updated: [TrustedDevice]) throws {
        if let persistenceWriter {
            try persistenceWriter(JSONEncoder().encode(updated))
        } else if !inMemory {
            try DeviceKeychain.write(JSONEncoder().encode(updated), query: query)
        }
        records = updated
    }
}
