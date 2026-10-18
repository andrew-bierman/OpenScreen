import Foundation

enum PairingDecision: String, Codable, Sendable {
    case waiting, accepted, declined, busy
}

struct PairingHello: Codable, Sendable, Equatable {
    var protocolVersion: Int = 2
    var requestID: UUID
    var displayName: String
    var requiresApproval: Bool

    var isValid: Bool {
        protocolVersion == 2 && !displayName.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
            && displayName.utf8.count <= 64
            && !displayName.unicodeScalars.contains { CharacterSet.controlCharacters.contains($0) }
    }
}

struct PairingResponse: Codable, Sendable, Equatable {
    var protocolVersion: Int = 2
    var requestID: UUID
    var decision: PairingDecision
    var receiverFingerprint: String
    var name: String

    var isValid: Bool {
        protocolVersion == 2 && receiverFingerprint.count == 64
            && receiverFingerprint.allSatisfy { "0123456789abcdef".contains($0) }
            && !name.isEmpty && name.utf8.count <= 64
            && !name.unicodeScalars.contains { CharacterSet.controlCharacters.contains($0) }
    }
}
