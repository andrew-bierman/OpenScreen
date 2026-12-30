import Foundation

/// Zero-dependency FIPS 180-4 SHA-256 and RFC 2104 HMAC-SHA256 implementation
/// producing identical results across Darwin and Linux without external crypto libraries.
public enum PureSHA256: Sendable {
    private static let k: [UInt32] = [
        0x428a2f98, 0x71374491, 0xb5c0fbcf, 0xe9b5dba5, 0x3956c25b, 0x59f111f1, 0x923f82a4, 0xab1c5ed5,
        0xd807aa98, 0x12835b01, 0x243185be, 0x550c7dc3, 0x72be5d74, 0x80deb1fe, 0x9bdc06a7, 0xc19bf174,
        0xe49b69c1, 0xefbe4786, 0x0fc19dc6, 0x240ca1cc, 0x2de92c6f, 0x4a7484aa, 0x5cb0a9dc, 0x76f988da,
        0x983e5152, 0xa831c66d, 0xb00327c8, 0xbf597fc7, 0xc6e00bf3, 0xd5a79147, 0x06ca6351, 0x14292967,
        0x27b70a85, 0x2e1b2138, 0x4d2c6dfc, 0x53380d13, 0x650a7354, 0x766a0abb, 0x81c2c92e, 0x92722c85,
        0xa2bfe8a1, 0xa81a664b, 0xc24b8b70, 0xc76c51a3, 0xd192e819, 0xd6990624, 0xf40e3585, 0x106aa070,
        0x19a4c116, 0x1e376c08, 0x2748774c, 0x34b0bcb5, 0x391c0cb3, 0x4ed8aa4a, 0x5b9cca4f, 0x682e6ff3,
        0x748f82ee, 0x78a5636f, 0x84c87814, 0x8cc70208, 0x90befffa, 0xa4506ceb, 0xbef9a3f7, 0xc67178f2
    ]

    public static func digest(_ bytes: [UInt8]) -> [UInt8] {
        var h0: UInt32 = 0x6a09e667
        var h1: UInt32 = 0xbb67ae85
        var h2: UInt32 = 0x3c6ef372
        var h3: UInt32 = 0xa54ff53a
        var h4: UInt32 = 0x510e527f
        var h5: UInt32 = 0x9b05688c
        var h6: UInt32 = 0x1f83d9ab
        var h7: UInt32 = 0x5be0cd19

        let bitLength = UInt64(bytes.count) &* 8
        var padded = bytes
        padded.append(0x80)
        while (padded.count % 64) != 56 {
            padded.append(0x00)
        }
        for shift in stride(from: 56, through: 0, by: -8) {
            padded.append(UInt8((bitLength >> shift) & 0xFF))
        }

        var w = [UInt32](repeating: 0, count: 64)
        var offset = 0
        while offset < padded.count {
            for i in 0..<16 {
                let base = offset + i * 4
                w[i] = (UInt32(padded[base]) << 24)
                    | (UInt32(padded[base + 1]) << 16)
                    | (UInt32(padded[base + 2]) << 8)
                    | UInt32(padded[base + 3])
            }
            for i in 16..<64 {
                let s0 = rotateRight(w[i - 15], by: 7) ^ rotateRight(w[i - 15], by: 18) ^ (w[i - 15] >> 3)
                let s1 = rotateRight(w[i - 2], by: 17) ^ rotateRight(w[i - 2], by: 19) ^ (w[i - 2] >> 10)
                w[i] = w[i - 16] &+ s0 &+ w[i - 7] &+ s1
            }

            var a = h0, b = h1, c = h2, d = h3, e = h4, f = h5, g = h6, h = h7
            for i in 0..<64 {
                let s1 = rotateRight(e, by: 6) ^ rotateRight(e, by: 11) ^ rotateRight(e, by: 25)
                let ch = (e & f) ^ ((~e) & g)
                let temp1 = h &+ s1 &+ ch &+ k[i] &+ w[i]
                let s0 = rotateRight(a, by: 2) ^ rotateRight(a, by: 13) ^ rotateRight(a, by: 22)
                let maj = (a & b) ^ (a & c) ^ (b & c)
                let temp2 = s0 &+ maj

                h = g
                g = f
                f = e
                e = d &+ temp1
                d = c
                c = b
                b = a
                a = temp1 &+ temp2
            }

            h0 = h0 &+ a
            h1 = h1 &+ b
            h2 = h2 &+ c
            h3 = h3 &+ d
            h4 = h4 &+ e
            h5 = h5 &+ f
            h6 = h6 &+ g
            h7 = h7 &+ h
            offset += 64
        }

        var output = [UInt8]()
        output.reserveCapacity(32)
        for word in [h0, h1, h2, h3, h4, h5, h6, h7] {
            output.append(UInt8((word >> 24) & 0xFF))
            output.append(UInt8((word >> 16) & 0xFF))
            output.append(UInt8((word >> 8) & 0xFF))
            output.append(UInt8(word & 0xFF))
        }
        return output
    }

    public static func digest(_ data: Data) -> [UInt8] {
        digest([UInt8](data))
    }

    public static func hexDigest(_ bytes: [UInt8]) -> String {
        hexString(digest(bytes))
    }

    public static func hexDigest(_ text: String) -> String {
        hexDigest([UInt8](text.utf8))
    }

    public static func hmac(key: [UInt8], message: [UInt8]) -> [UInt8] {
        let blockSize = 64
        var normalizedKey = key.count > blockSize ? digest(key) : key
        if normalizedKey.count < blockSize {
            normalizedKey.append(contentsOf: repeatElement(0, count: blockSize - normalizedKey.count))
        }

        var oKeyPad = [UInt8](repeating: 0, count: blockSize)
        var iKeyPad = [UInt8](repeating: 0, count: blockSize)
        for i in 0..<blockSize {
            oKeyPad[i] = normalizedKey[i] ^ 0x5c
            iKeyPad[i] = normalizedKey[i] ^ 0x36
        }

        var inner = [UInt8]()
        inner.reserveCapacity(blockSize + message.count)
        inner.append(contentsOf: iKeyPad)
        inner.append(contentsOf: message)
        let innerHash = digest(inner)

        var outer = [UInt8]()
        outer.reserveCapacity(blockSize + 32)
        outer.append(contentsOf: oKeyPad)
        outer.append(contentsOf: innerHash)
        return digest(outer)
    }

    public static func hexString(_ bytes: [UInt8]) -> String {
        let hexChars: [UInt8] = Array("0123456789abcdef".utf8)
        var out = [UInt8]()
        out.reserveCapacity(bytes.count * 2)
        for byte in bytes {
            out.append(hexChars[Int(byte >> 4)])
            out.append(hexChars[Int(byte & 0x0F)])
        }
        return String(decoding: out, as: UTF8.self)
    }

    /// Constant-time byte-array equality resistant to timing side channels.
    public static func constantTimeEqual(_ lhs: [UInt8], _ rhs: [UInt8]) -> Bool {
        guard lhs.count == rhs.count else { return false }
        var diff: UInt8 = 0
        for i in lhs.indices {
            diff |= lhs[i] ^ rhs[i]
        }
        return diff == 0
    }

    private static func rotateRight(_ value: UInt32, by count: UInt32) -> UInt32 {
        (value >> count) | (value << (32 &- count))
    }
}

public enum RelayTokenError: Error, Equatable, Sendable {
    case invalidKey
    case invalidSessionID
    case invalidTargetURL
    case invalidTTL
    case malformedToken
    case unknownKeyID
    case signatureMismatch
    case sessionMismatch
    case targetURLMismatch
    case privacyScopeMismatch
    case expired
}

/// Verified claims extracted from an ephemeral relay token (never prints secrets or raw URLs).
public struct RelayTokenClaims: Equatable, Sendable, CustomStringConvertible, CustomDebugStringConvertible {
    public let keyID: String
    public let sessionID: String
    public let targetURLHash: String
    public let expiresAt: Date
    public let isPrivate: Bool

    public var description: String {
        "RelayTokenClaims(keyID: \(keyID), session: \(sessionID), private: \(isPrivate), expiresAt: \(Int(expiresAt.timeIntervalSince1970)))"
    }
    public var debugDescription: String { description }

    public init(
        keyID: String,
        sessionID: String,
        targetURLHash: String,
        expiresAt: Date,
        isPrivate: Bool
    ) {
        self.keyID = keyID
        self.sessionID = sessionID
        self.targetURLHash = targetURLHash
        self.expiresAt = expiresAt
        self.isPrivate = isPrivate
    }
}

/// Ephemeral per-session HMAC-SHA256 token signer with constant-time verification and instant key rotation.
public struct RelayTokenSigner: Sendable, CustomStringConvertible, CustomDebugStringConvertible {
    public static let minKeyBytes = 16
    public static let defaultMaxTTL: TimeInterval = 3600
    public static let defaultClockSkew: TimeInterval = 5

    public private(set) var keyID: String
    private var keyBytes: [UInt8]
    public let maxTTL: TimeInterval
    public let clockSkew: TimeInterval

    /// Redacts the signing key completely from logs and diagnostics.
    public var description: String { "RelayTokenSigner(keyID: \(keyID), key: <redacted>)" }
    public var debugDescription: String { description }

    public init(
        key: Data? = nil,
        keyID: String = Self.makeRandomKeyID(),
        maxTTL: TimeInterval = defaultMaxTTL,
        clockSkew: TimeInterval = defaultClockSkew
    ) throws {
        let resolvedKey: [UInt8]
        if let key {
            guard key.count >= Self.minKeyBytes else { throw RelayTokenError.invalidKey }
            resolvedKey = [UInt8](key)
        } else {
            resolvedKey = Self.makeRandomBytes(count: 32)
        }
        guard Self.isValidTokenField(keyID) else { throw RelayTokenError.invalidKey }
        self.keyID = keyID
        self.keyBytes = resolvedKey
        self.maxTTL = (maxTTL.isFinite && maxTTL > 0) ? maxTTL : Self.defaultMaxTTL
        self.clockSkew = (clockSkew.isFinite && clockSkew >= 0) ? clockSkew : Self.defaultClockSkew
    }

    /// Rotates the active ephemeral signing key, immediately revoking every previously minted token.
    public mutating func rotateKey(newKey: Data? = nil, newKeyID: String = Self.makeRandomKeyID()) throws {
        let resolved: [UInt8]
        if let newKey {
            guard newKey.count >= Self.minKeyBytes else { throw RelayTokenError.invalidKey }
            resolved = [UInt8](newKey)
        } else {
            resolved = Self.makeRandomBytes(count: 32)
        }
        guard Self.isValidTokenField(newKeyID), newKeyID != keyID else {
            throw RelayTokenError.invalidKey
        }
        keyBytes = resolved
        keyID = newKeyID
    }

    /// Mints an ephemeral HMAC-SHA256 token bound to `(sessionID, targetURLHash, expiresAt, isPrivate)`.
    public func mint(
        sessionID: String,
        targetURL: URL,
        ttl: TimeInterval = 300,
        isPrivate: Bool = false,
        now: Date = Date()
    ) throws -> String {
        guard Self.isValidTokenField(sessionID) else { throw RelayTokenError.invalidSessionID }
        guard SafeURL.isNetworkMedia(targetURL) else { throw RelayTokenError.invalidTargetURL }
        guard ttl.isFinite, ttl > 0, ttl <= maxTTL else { throw RelayTokenError.invalidTTL }

        let targetHash = PureSHA256.hexDigest(targetURL.absoluteString)
        let expSeconds = Int64((now.timeIntervalSince1970 + ttl).rounded(.down))
        let privFlag = isPrivate ? "1" : "0"
        let payload = "v1|\(keyID)|\(sessionID)|\(targetHash)|\(expSeconds)|\(privFlag)"
        let payloadEncoded = Self.base64URLEncode([UInt8](payload.utf8))
        let sig = PureSHA256.hmac(key: keyBytes, message: [UInt8](payloadEncoded.utf8))
        let sigEncoded = Self.base64URLEncode(sig)
        return "\(payloadEncoded).\(sigEncoded)"
    }

    /// Verifies token signature in constant time and enforces key ID, session ID, target URL hash,
    /// privacy scope, and expiry with bounded clock skew.
    public func verify(
        token: String,
        expectedSessionID: String,
        expectedTargetURL: URL,
        expectedPrivate: Bool,
        now: Date = Date()
    ) throws -> RelayTokenClaims {
        let segments = token.split(separator: ".", omittingEmptySubsequences: false)
        guard segments.count == 2 else { throw RelayTokenError.malformedToken }
        let payloadEncoded = String(segments[0])
        let sigEncoded = String(segments[1])
        guard !payloadEncoded.isEmpty,
              let payloadBytes = Self.base64URLDecode(payloadEncoded),
              let payloadString = String(bytes: payloadBytes, encoding: .utf8) else {
            throw RelayTokenError.malformedToken
        }

        let fields = payloadString.split(separator: "|", omittingEmptySubsequences: false)
        guard fields.count == 6,
              fields[0] == "v1",
              let expSeconds = Int64(fields[4]),
              fields[5] == "0" || fields[5] == "1" else {
            throw RelayTokenError.malformedToken
        }

        let tokenKeyID = String(fields[1])
        guard tokenKeyID == keyID else {
            throw RelayTokenError.unknownKeyID
        }

        guard let providedSig = Self.base64URLDecode(sigEncoded),
              providedSig.count == 32,
              Self.base64URLEncode(providedSig) == sigEncoded else {
            throw RelayTokenError.signatureMismatch
        }

        let expectedSig = PureSHA256.hmac(key: keyBytes, message: [UInt8](payloadEncoded.utf8))
        guard PureSHA256.constantTimeEqual(providedSig, expectedSig) else {
            throw RelayTokenError.signatureMismatch
        }

        let sessionID = String(fields[2])
        guard sessionID == expectedSessionID else {
            throw RelayTokenError.sessionMismatch
        }

        let targetHash = String(fields[3])
        let expectedHash = PureSHA256.hexDigest(expectedTargetURL.absoluteString)
        guard PureSHA256.constantTimeEqual([UInt8](targetHash.utf8), [UInt8](expectedHash.utf8)) else {
            throw RelayTokenError.targetURLMismatch
        }

        let isPrivate = fields[5] == "1"
        guard isPrivate == expectedPrivate else {
            throw RelayTokenError.privacyScopeMismatch
        }

        let expiresAt = Date(timeIntervalSince1970: TimeInterval(expSeconds))
        let nowSeconds = now.timeIntervalSince1970
        guard TimeInterval(expSeconds) + clockSkew >= nowSeconds,
              TimeInterval(expSeconds) <= nowSeconds + maxTTL + clockSkew else {
            throw RelayTokenError.expired
        }

        return RelayTokenClaims(
            keyID: tokenKeyID,
            sessionID: sessionID,
            targetURLHash: targetHash,
            expiresAt: expiresAt,
            isPrivate: isPrivate
        )
    }

    private static func isValidTokenField(_ text: String) -> Bool {
        guard !text.isEmpty, text.utf8.count <= 128 else { return false }
        return text.utf8.allSatisfy { b in
            (b >= 48 && b <= 57) || (b >= 65 && b <= 90) || (b >= 97 && b <= 122) || b == 45 || b == 95
        }
    }

    public static func makeRandomKeyID() -> String {
        "k-\(PureSHA256.hexString(makeRandomBytes(count: 8)))"
    }

    private static func makeRandomBytes(count: Int) -> [UInt8] {
        var rng = SystemRandomNumberGenerator()
        var out = [UInt8]()
        out.reserveCapacity(count)
        for _ in 0..<count {
            out.append(UInt8.random(in: 0...255, using: &rng))
        }
        return out
    }

    private static func base64URLEncode(_ bytes: [UInt8]) -> String {
        Data(bytes)
            .base64EncodedString()
            .replacingOccurrences(of: "+", with: "-")
            .replacingOccurrences(of: "/", with: "_")
            .replacingOccurrences(of: "=", with: "")
    }

    private static func base64URLDecode(_ text: String) -> [UInt8]? {
        var standard = text
            .replacingOccurrences(of: "-", with: "+")
            .replacingOccurrences(of: "_", with: "/")
        let remainder = standard.count % 4
        if remainder == 1 { return nil }
        if remainder > 0 {
            standard.append(String(repeating: "=", count: 4 - remainder))
        }
        guard let data = Data(base64Encoded: standard) else { return nil }
        return [UInt8](data)
    }
}
