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
        protocolVersion == 2
            && displayName.utf8.count <= 64
            && displayName.unicodeScalars.contains { !CharacterSet.whitespacesAndNewlines.contains($0) }
            && !PairingWireValidation.containsControlCharacter(displayName)
    }
}

struct PairingResponse: Codable, Sendable, Equatable {
    var protocolVersion: Int = 2
    var requestID: UUID
    var decision: PairingDecision
    var receiverFingerprint: String
    var name: String

    var isValid: Bool {
        protocolVersion == 2
            && PairingWireValidation.isLowercaseHex64(receiverFingerprint)
            && !name.isEmpty && name.utf8.count <= 64
            && !PairingWireValidation.containsControlCharacter(name)
    }
}

private enum PairingWireValidation {
    static func isLowercaseHex64(_ value: String) -> Bool {
        guard value.utf8.count == 64 else { return false }
        for byte in value.utf8 {
            let isDigit = byte >= 48 && byte <= 57      // '0'...'9'
            let isHexLower = byte >= 97 && byte <= 102  // 'a'...'f'
            if !isDigit && !isHexLower { return false }
        }
        return true
    }

    static func containsControlCharacter(_ value: String) -> Bool {
        for byte in value.utf8 {
            if byte < 0x20 || byte == 0x7F { return true }
            if byte >= 0x80 {
                return value.unicodeScalars.contains { CharacterSet.controlCharacters.contains($0) }
            }
        }
        return false
    }
}
