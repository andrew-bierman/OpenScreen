# Pairing libraries and transport assessment

Assessed 2026-10-18 against installed Xcode 26.5 and the official upstream repositories. This records dependency choices and observed build failures; it does not qualify physical pairing or playback.

## Decision

Use Network.framework Bonjour discovery and a mutual-certificate TLS connection for approval and subsequent control. Security.framework owns persistent P-256 keys and Keychain storage; Apple Swift Certificates creates X.509 certificates, and Swift ASN.1 serializes DER. Reuse existing bounded receiver packet framing. Do not implement cryptographic algorithms, ASN.1 encoding, or custom key exchange.

The phone selects a nearby TV; an unknown peer cannot send commands until the TV explicitly approves it. Both sides then remember the other certificate fingerprint. TLS possession proof authenticates remembered connections; the fingerprint is taken from the actual peer certificate, not a hello or Bonjour claim. Keep the prior manual-PSK protocol isolated for regression coverage, outside the default user interface.

## Exact dependencies

Tags and revisions were checked through the official repositories' tag refs, and the X509/ASN1 revisions matched the resolved local checkouts.

| Repository | Exact tag | Commit | Role | Top-level license |
| --- | --- | --- | --- | --- |
| apple/swift-certificates | 1.21.0 | ff86b924ead66f853b8baf91f3c41926a8f36177 | X509 certificate construction and SecKey signing wrapper | Apache-2.0 |
| apple/swift-asn1 | 1.7.3 | 3b6410f7dee09eb33cdd26260c5fd47fda19b0e2 | DER serialization | Apache-2.0 |
| apple/swift-crypto | 4.5.2 | da9d28d69ebe3894b18376c8f2395c2f37b8448f | X509 transitive cryptographic support and CryptoExtras | Apache-2.0, with upstream bundled-source notices |

X509 1.21.0 declares Swift tools 6.1 and permits Swift Crypto 3.12.3 through versions below 6.0.0, plus Swift ASN.1 from 1.1.0. Crypto 4.5.2 declares Swift tools 6.1. These requirements fit the installed Swift 6.3.2 toolchain. Exact project constraints and the checked-in package lock must preserve the reviewed versions. [X509 manifest](https://github.com/apple/swift-certificates/blob/1.21.0/Package.swift), [Crypto manifest](https://github.com/apple/swift-crypto/blob/4.5.2/Package.swift).

The released X509 Certificate.PrivateKey initializer accepts a Security SecKey directly. This allows a permanent Keychain-backed signing key without exporting its private bytes. Public SecIdentityCreate pairs the generated SecCertificate with its corresponding SecKey; the installed iOS/tvOS SDK declares availability from 11.2. Do not substitute the macOS-only SecIdentityCreateWithCertificate. Runtime construction and a real mutual-TLS handshake remain verification gates. [Released SecKey support](https://github.com/apple/swift-certificates/blob/1.21.0/Sources/X509/CertificatePrivateKey.swift), [Apple identity guidance](https://developer.apple.com/forums/thread/797509).

## Why Crypto 4.5.2 instead of initially resolved 5.0.1

The initial dependency graph resolved Crypto 5.0.1. Xcode then failed while linking the X509 package product because the generated Crypto package framework contained Info.plist and its privacy resource bundle but no Mach-O binary. The missing path was Crypto_17A3B1FFC41E47_PackageProduct.framework/Crypto_17A3B1FFC41E47_PackageProduct. This occurred in package-product linkage, before application runtime or pairing code execution; it is not evidence of a failure in the new approval state machine.

Upstream issue 435 describes exactly this path and failure. On Apple platforms Crypto re-exports CryptoKit and can have no exported symbols; Xcode 26's test dependency packaging produces an empty dynamic framework in that case. Upstream PR 436 added a module anchor outside platform conditionals. It merged into the 4.x release line at commit 1b6b2e274e85105bfa155183145a1dcfd63331f1 and is included in 4.5.0 and 4.5.2. [Issue 435](https://github.com/apple/swift-crypto/issues/435), [PR 436](https://github.com/apple/swift-crypto/pull/436), [4.5.2 anchor source](https://github.com/apple/swift-crypto/blob/4.5.2/Sources/Crypto/Util/BoringSSL/_CryptoModuleAnchor.swift).

The resolved 5.0.1 checkout did not contain that anchor. Root then removed unnecessary direct X509/Crypto/ASN1 product dependencies from the app-hosted iOS unit-test target; with the app alone consuming X509, the three new in-memory trust tests passed under 5.0.1. That pass predates the 4.5.2 pin and must not be attributed to the version change. The TV test graph still has multiple consumers of shared identity sources/X509, so the supported upstream anchor fix prevents the known Xcode 26 packaging failure in that graph rather than relying only on pruning redundant dependencies. Pinning the supported 4.5.2 release selects the upstream fix while staying within X509's declared range. Choosing 4.3.x would predate the fix. Do not modify vendored package sources or synthesize a missing framework binary. Crypto 5.0's release notes also describe alignment with Xcode 27 CryptoKit; an update to that line needs a fresh toolchain/linkage check. [4.5.0 release](https://github.com/apple/swift-crypto/releases/tag/4.5.0), [4.5.2 release](https://github.com/apple/swift-crypto/releases/tag/4.5.2), [5.0 release notes](https://github.com/apple/swift-crypto/releases/tag/5.0.0).

Observed failure: XcodeBuildMCP log test_sim_2026-10-18T20-12-36-276Z_pid52544_064d302b.log, X509 product linker stage. Successful linkage after the pin must be recorded separately in docs/VERIFICATION.md; this assessment does not claim it has passed.

## License and distribution implications

The three projects' top-level licenses are Apache 2.0. They permit open-source and commercial distribution subject to license conditions, including preserving required license/notice material, documenting modifications when applicable, and respecting the license's patent and trademark provisions. They do not require relicensing OpenScreen's original MIT code as Apache. [X509 license](https://github.com/apple/swift-certificates/blob/1.21.0/LICENSE.txt), [ASN1 license](https://github.com/apple/swift-asn1/blob/1.7.3/LICENSE.txt), [Crypto license](https://github.com/apple/swift-crypto/blob/4.5.2/LICENSE.txt).

Preserve the upstream NOTICE files as well as LICENSE files. X509's notice includes SwiftNIO-derived scripts and Webpki-derived test data under its separate ISC terms; tests are distinct from app runtime. Crypto's notice includes Wycheproof test vectors and SwiftNIO derivations. Crypto also vendors BoringSSL and XKCP source; their source-level attribution remains relevant when distributing source or linked components. Do not collapse the repository's entire contents into a claim that every file has only the top-level license. Include the actual linked component notices in release materials. [X509 notices](https://github.com/apple/swift-certificates/blob/1.21.0/NOTICE.txt), [ASN1 notices](https://github.com/apple/swift-asn1/blob/1.7.3/NOTICE.txt), [Crypto notices](https://github.com/apple/swift-crypto/blob/4.5.2/NOTICE.txt).

Apple OS frameworks remain subject to platform/SDK terms and are not bundled as open-source library code. No hosted service, account infrastructure, app telemetry dependency, or private credential is required by this pairing design.

## Alternatives

MultipeerConnectivity is present in the installed Xcode 26.5 tvOS SDK and supports required encryption. Apple's TN3213 announces deprecation of the entire framework in Xcode 27 and recommends Network.framework. The technote also says the older NWConnection/NWListener/NWBrowser APIs can implement its approach. Adding MPC only for enrollment would add lifecycle/concurrency work before a future migration; it is not selected. [Apple TN3213](https://developer.apple.com/documentation/technotes/tn3213-moving-from-multipeer-connectivity-to-network-framework).

DeviceDiscoveryUI provides encrypted application-service connections, but its tvOS picker starts on the TV, lists compatible phone/tablet/watch devices, and requires the Apple TV default user's iCloud account or family. Apple's tvOS support notes restrict it to Apple TV 4K; its picker displays no local devices in Simulator. These constraints do not match the approved phone-first general LAN picker and simulator workflow. It remains useful for a future compatible-device path, rather than a universal replacement. [DeviceDiscoveryUI overview](https://developer.apple.com/documentation/devicediscoveryui), [TV application-service flow](https://developer.apple.com/documentation/devicediscoveryui/connecting-a-tvos-app-to-other-devices-over-the-local-network).

## Threat boundary and required verification

First-use TV approval is trust on first use on a trusted LAN. A name, Bonjour TXT record, certificate common name or self-signed certificate does not independently prove which physical device is requesting access. Mutual TLS plus a remembered pin protects subsequent connections against substitution while keys remain private; it does not retroactively eliminate active interception during the first unverified pairing. Keep this limitation explicit. Optional verified QR or a matching TLS-bound number could strengthen first use later; do not claim that name-only approval already provides that guarantee.

Require actual peer certificates, validate the selected TV ID against the certificate-derived identity, keep all media commands and playback metadata behind the approval gate, expire pending requests, reject stale approval callbacks, and revoke active channels by authenticated fingerprint. Bound persisted peers to eight in non-synchronizing ThisDeviceOnly Keychain storage. Changed known TV pins require explicit forget/re-pair; Keychain failure must not silently fall back to plaintext or automatic trust.

Required evidence includes missing/wrong certificates, pre-approval commands/status, rejected and expired requests, stale acceptance, pin changes, per-device revocation, restart persistence, and fresh simulator-to-physical-TV discovery/approval. A successful package build is not any of those runtime results.
