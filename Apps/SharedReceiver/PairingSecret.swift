import Foundation
import Security

struct PairingSecret: Sendable {
    let bytes: Data
    let expires: Date
    var code: String { bytes.map { String(format: "%02x", $0) }.joined() }
    init(now: Date = Date()) throws {
        var buffer = [UInt8](repeating: 0, count: 16)
        guard SecRandomCopyBytes(kSecRandomDefault, buffer.count, &buffer) == errSecSuccess else {
            throw CocoaError(.coderInvalidValue)
        }
        bytes = Data(buffer); expires = now.addingTimeInterval(600)
    }
    static func decode(_ code: String) -> Data? {
        let chars = Array(code.trimmingCharacters(in: .whitespacesAndNewlines))
        guard chars.count == 32 else { return nil }
        var bytes = Data()
        for index in stride(from: 0, to: 32, by: 2) {
            guard let byte = UInt8(String(chars[index...index + 1]), radix: 16) else { return nil }
            bytes.append(byte)
        }
        return bytes
    }
    func isValid(at now: Date) -> Bool { now < expires }
}
