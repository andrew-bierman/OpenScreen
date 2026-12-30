import Foundation
import Security

struct PairingSecret: Sendable {
    private static let hexDigits: [UInt8] = Array("0123456789abcdef".utf8)

    let bytes: Data
    let expires: Date
    var code: String {
        String(unsafeUninitializedCapacity: bytes.count * 2) { buffer in
            var index = 0
            for byte in bytes {
                buffer[index] = Self.hexDigits[Int(byte >> 4)]
                buffer[index &+ 1] = Self.hexDigits[Int(byte & 0x0F)]
                index &+= 2
            }
            return index
        }
    }
    init(now: Date = Date()) throws {
        var buffer = [UInt8](repeating: 0, count: 16)
        guard SecRandomCopyBytes(kSecRandomDefault, buffer.count, &buffer) == errSecSuccess else {
            throw CocoaError(.coderInvalidValue)
        }
        bytes = Data(buffer); expires = now.addingTimeInterval(600)
    }
    static func decode(_ code: String) -> Data? {
        let utf8 = code.utf8
        let trimmed: String
        if let first = utf8.first, let last = utf8.last,
           first > 0x20, first < 0x80, last > 0x20, last < 0x80 {
            trimmed = code
        } else {
            trimmed = code.trimmingCharacters(in: .whitespacesAndNewlines)
        }
        guard trimmed.utf8.count == 32 else { return nil }
        var bytes = Data(count: 16)
        let valid = bytes.withUnsafeMutableBytes { rawBuffer -> Bool in
            guard let dst = rawBuffer.baseAddress?.assumingMemoryBound(to: UInt8.self) else { return false }
            var iter = trimmed.utf8.makeIterator()
            for outIndex in 0..<16 {
                guard let highByte = iter.next(), let lowByte = iter.next(),
                      let high = hexNibble(highByte), let low = hexNibble(lowByte) else {
                    return false
                }
                dst[outIndex] = (high << 4) | low
            }
            return true
        }
        return valid ? bytes : nil
    }
    private static func hexNibble(_ byte: UInt8) -> UInt8? {
        switch byte {
        case 48...57: return byte &- 48       // '0'...'9'
        case 65...70: return byte &- 55       // 'A'...'F'
        case 97...102: return byte &- 87      // 'a'...'f'
        default: return nil
        }
    }
    func isValid(at now: Date) -> Bool { now < expires }
}
