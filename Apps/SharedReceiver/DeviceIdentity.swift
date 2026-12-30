import CryptoKit
import Foundation
import Security
import SwiftASN1
import X509

/// Immutable Keychain-backed identity. Key generation and certificate signing can take seconds on a
/// cold simulator, so loading runs off the main actor. The `SecIdentity` is never mutated and is only
/// read on the main actor after `load` returns (to build the TLS parameters), which makes the
/// unchecked conformance sound.
struct DeviceIdentity: @unchecked Sendable {
    let identity: SecIdentity
    let fingerprint: String

    static func load(namespace: String) throws -> Self {
        let service = try DeviceKeychain.service(namespace: namespace)
        let tag = Data("\(service).identity-key-v2".utf8)
        let keyQuery: [String: Any] = [kSecClass as String: kSecClassKey,
                                      kSecAttrKeyType as String: kSecAttrKeyTypeECSECPrimeRandom,
                                      kSecAttrKeyClass as String: kSecAttrKeyClassPrivate,
                                      kSecAttrApplicationTag as String: tag,
                                      kSecAttrSynchronizable as String: false]
        let certificateQuery: [String: Any] = [kSecClass as String: kSecClassGenericPassword,
                                              kSecAttrService as String: service,
                                              kSecAttrAccount as String: "identity-certificate-v2",
                                              kSecAttrSynchronizable as String: false]
        let savedCertificate = try DeviceKeychain.read(certificateQuery)
        var lookup = keyQuery
        lookup[kSecReturnRef as String] = true
        lookup[kSecMatchLimit as String] = kSecMatchLimitOne
        var result: CFTypeRef?
        let lookupStatus = SecItemCopyMatching(lookup as CFDictionary, &result)
        let key: SecKey
        if lookupStatus == errSecSuccess {
            guard let result, CFGetTypeID(result) == SecKeyGetTypeID() else { throw DeviceTrustError.invalidIdentity }
            key = result as! SecKey
        } else if lookupStatus == errSecItemNotFound {
            // A certificate without its private key must never silently become a new identity.
            guard savedCertificate == nil else { throw DeviceTrustError.invalidIdentity }
            let attributes: [String: Any] = [kSecAttrKeyType as String: kSecAttrKeyTypeECSECPrimeRandom,
                                             kSecAttrKeySizeInBits as String: 256,
                                             kSecPrivateKeyAttrs as String: [
                                                kSecAttrIsPermanent as String: true,
                                                kSecAttrApplicationTag as String: tag,
                                                kSecAttrAccessible as String: kSecAttrAccessibleAfterFirstUnlockThisDeviceOnly,
                                                kSecAttrSynchronizable as String: false]]
            var error: Unmanaged<CFError>?
            guard let created = SecKeyCreateRandomKey(attributes as CFDictionary, &error) else {
                throw DeviceTrustError.invalidIdentity
            }
            key = created
        } else { throw DeviceTrustError.keychain(lookupStatus) }

        let certificateData: Data
        if let savedCertificate { certificateData = savedCertificate }
        else {
            certificateData = try makeCertificateData(key: key, commonName: "OpenScreen device")
            try DeviceKeychain.write(certificateData, query: certificateQuery)
        }
        return try makeIdentity(key: key, certificateData: certificateData)
    }

    static func ephemeral(commonName: String = "OpenScreen test device") throws -> Self {
        let attributes: [String: Any] = [
            kSecAttrKeyType as String: kSecAttrKeyTypeECSECPrimeRandom,
            kSecAttrKeySizeInBits as String: 256
        ]
        var error: Unmanaged<CFError>?
        guard let key = SecKeyCreateRandomKey(attributes as CFDictionary, &error) else {
            throw DeviceTrustError.invalidIdentity
        }
        let certificateData = try makeCertificateData(key: key, commonName: commonName)
        return try makeIdentity(key: key, certificateData: certificateData)
    }

    private static func makeCertificateData(key: SecKey, commonName: String) throws -> Data {
        let signingKey = try Certificate.PrivateKey(key)
        let name = try DistinguishedName { CommonName(commonName) }
        let now = Date()
        let certificate = try Certificate(
            version: .v3, serialNumber: .init(), publicKey: signingKey.publicKey,
            notValidBefore: now.addingTimeInterval(-300),
            notValidAfter: now.addingTimeInterval(10 * 365 * 24 * 60 * 60),
            issuer: name, subject: name, signatureAlgorithm: .ecdsaWithSHA256,
            extensions: try Certificate.Extensions {
                Critical(BasicConstraints.notCertificateAuthority)
                Critical(KeyUsage(digitalSignature: true))
                try ExtendedKeyUsage([.serverAuth, .clientAuth])
            }, issuerPrivateKey: signingKey)
        var serializer = DER.Serializer()
        try serializer.serialize(certificate)
        return Data(serializer.serializedBytes)
    }

    nonisolated static func sha256Hex(_ data: Data) -> String {
        let digest = SHA256.hash(data: data)
        let hexDigits: [UInt8] = [
            48, 49, 50, 51, 52, 53, 54, 55, 56, 57,
            97, 98, 99, 100, 101, 102
        ]
        var bytes: [UInt8] = []
        bytes.reserveCapacity(64)
        for byte in digest {
            bytes.append(hexDigits[Int(byte >> 4)])
            bytes.append(hexDigits[Int(byte & 0x0F)])
        }
        return String(decoding: bytes, as: UTF8.self)
    }

    private static func makeIdentity(key: SecKey, certificateData: Data) throws -> Self {
        guard let certificate = SecCertificateCreateWithData(nil, certificateData as CFData),
              let identity = SecIdentityCreate(nil, certificate, key) else { throw DeviceTrustError.invalidIdentity }
        return Self(identity: identity, fingerprint: sha256Hex(certificateData))
    }
}
