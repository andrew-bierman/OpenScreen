---
title: Local TV discovery and approval
type: feat
date: 2026-10-18
artifact_contract: ce-unified-plan/v1
product_contract_source: user-approved-local-tv-flow
execution: code
---
# Local TV discovery and approval

## Goal Capsule

- Objective: Choose a nearby TV, approve the first connection on that TV, and reconnect without typing a cryptographic secret.
- Authority: The user approved this flow after rejecting the current 32-character entry screen. Continue implementation without another permission checkpoint.
- Means: Apple networking and security frameworks, an explicit receiver approval screen, and per-device credentials in Keychain.
- Execution: Characterize authorization failures before replacing the old flow; verify discovery and approval across iOS simulator and physical Apple TV.
- Stop conditions: Do not silently substitute plaintext enrollment, trust Bonjour identity claims, or describe first-use approval as verified device identity.

## Product Contract

### Problem Frame

The current TV displays a transport secret and an empty player before playback. The phone already discovers local TVs, but requires transcription of all 32 hexadecimal characters. That is development machinery exposed as product UI. Replace that normal flow while retaining authenticated encrypted control behind the scenes.

### Requirements

- R1. The phone lists nearby OpenScreen TVs by name. Tapping one requests permission without code entry.
- R2. The TV displays an Allow/Decline prompt for the requesting phone. Reject, timeout, cancellation and stale callbacks cannot grant access.
- R3. Each device owns a local certificate identity. Approval stores the peer certificate fingerprint as a remembered trust relationship; subsequent connections prove possession of the corresponding private key without another prompt.
- R4. The user can forget a TV on the phone and revoke remembered phones on the TV. A revoked certificate cannot regain authorized control without a new explicit TV approval.
- R5. Names, Bonjour TXT records and peer identifiers are untrusted hints. Do not claim they prove the physical identity of a device.
- R6. Idle TV UI shows useful discovery instructions and approval state without an empty VideoPlayer or spinner. Existing playback remains visible during an approval request.
- R7. Existing receiver-owned playback, queue, Multiview, private-source cleanup and authenticated command validation continue to work.
- R8. Never put credentials in UserDefaults, Bonjour, logs, screenshots or committed test configuration. Persistent pairing records contain no media URLs, browsing data or cookies.

### Acceptance Examples

- AE1. Fresh phone and TV: select the discovered TV; approve on TV; phone receives authenticated status and then permits playback commands.
- AE2. Denied or expired approval: phone shows a recoverable refusal; no credential becomes usable and no media loads.
- AE3. Relaunch both apps: the same phone reconnects using its saved relationship; a second phone still requires approval.
- AE4. Revoke the first phone: its existing control connection closes and its saved credential no longer authenticates; TV-owned playback can continue.
- AE5. Start while idle: a clear ready screen appears with no player. Start while playing: approval UI does not reset playback or queue.

### Scope Boundaries

Normal pairing does not require a QR code or short code. Those remain roadmap recovery options if discovery cannot be made reliable. This unit does not change other receiver families, implement a relay, or promise background discovery. First-use proximity or approval is not account-based identity verification.

## Planning Contract

### Key Technical Decisions

- KTD1. Use one Network.framework mutual-certificate TLS connection for both first approval and normal control, reusing SecureReceiverChannel packet framing. Require a presented certificate on both ends; derive channel identity from its actual DER SHA-256 fingerprint, never a claimed phone ID. The TV command gate opens only after a valid hello and either saved trust or explicit local approval. Do not create a second PSK enrollment/control protocol or rotate the listener when trust changes.
- KTD2. Introduce a distinct versioned Bonjour service for the production certificate protocol. Its public stable TV ID is derived from the TV certificate SHA-256 fingerprint. A name/TXT ID is a routing hint; the phone validates the actual TLS certificate before trusting that identity. The prior TLS-PSK protocol remains an isolated regression helper behind an explicit legacy host initializer, with no manual-code route in production UI.
- KTD3. Use Security.framework SecKeyCreateRandomKey for a permanent P-256 signing key and Apple swift-certificates X509 to create and DER-serialize a self-signed certificate. Pin swift-certificates 1.21.0; lock and audit its Apple swift-asn1/swift-crypto dependencies. Its Certificate.PrivateKey(SecKey) initializer signs without exporting private-key bytes. SecCertificateCreateWithData and public SecIdentityCreate(nil, certificate, key) construct the Network TLS identity. Persist certificates, private keys and at most eight trusted-peer records in namespaced Keychain items with ThisDeviceOnly accessibility and no synchronization. Inject in-memory stores for deterministic tests.
- KTD4. Treat first approval as trust on first use on a trusted LAN. A phone display name, discovery record and first-use self-signed certificate are not verified physical identity. Require a local remote-control action on TV, accept one pending request, expire it promptly, and document that active first-use impersonation is not eliminated. A matching number derived through a public TLS exporter could strengthen optional visual verification without typing; do not invent a cryptographic protocol or make it a hidden requirement of the approved normal flow. QR/stronger verification remains follow-up unless deliberately implemented and tested.
- KTD5. Network and Security verification callbacks run on explicitly configured queues. Serialize connection state, make a bounded actor hop for UI/model events, and validate generation/request IDs again after the hop. Never block a framework verification queue waiting for user interaction; establish mutually encrypted TLS under an explicit first-use/pin policy, then await TV approval at the application layer. Require actual peer certificate evidence before exposing pending approval.
- KTD6. Separate trust from playback lifecycle. Revoking a peer removes its saved fingerprint and closes connections authenticated by that fingerprint. Queue, players, monitoring and other trusted phones remain active. The current ReceiverHost.start()/revoke() reset playback, so they are not suitable per-phone revocation primitives.
- KTD7. The phone persists a TV fingerprint only after acceptance and refuses an existing TV identity change until explicit forget/re-pair. The TV persists the phone fingerprint before sending acceptance. Store no browsing/session/source data in either trust record. Subsequent remembered control uses the same mutual TLS protocol and fresh possession proof, not a certificate hash sent in an application packet.

### Evidence and Framework Fit

The installed Xcode 26.5 iOS and tvOS SDKs publicly declare SecIdentityCreate with iOS/tvOS 11.2 availability. It directly pairs a matching SecCertificate and SecKey; do not use macOS-only SecIdentityCreateWithCertificate or depend on implicit Keychain matching. Network.framework uses Security TLS identity and peer-certificate verification callbacks; require peer authentication on both sides and reject connections with no certificate.

Official Apple swift-certificates release 1.21.0 was published 2026-09-22, uses Swift tools 6.1, and exposes the X509 product under Apache 2.0. Its released CertificatePrivateKey.swift has a public SecKey initializer and publicKey property, allowing certificate creation with a Keychain-backed signing key. SwiftASN1 performs DER serialization; do not handwrite ASN.1 or a signing/key-exchange algorithm. Runtime identity creation and TLS acceptance are explicit implementation prerequisite checks before UI integration.

MultipeerConnectivity is present in the installed tvOS SDK and supports encryption-required sessions. It was evaluated and not selected because current Apple documentation deprecates it in favor of Network.framework. It would also require handling private-serial-queue session delegates and unspecified-queue advertiser callbacks. Do not add a new MPC dependency as an unreviewed fallback if identity setup fails.

DeviceDiscoveryUI is not selected: its TV-initiated discovery and Apple account/family constraints fit a different interaction than the approved phone-initiated LAN picker. The retained Network transport and maintained Apple certificate library meet the approved flow without those constraints.

Sources: [Apple swift-certificates release](https://github.com/apple/swift-certificates/releases/tag/1.21.0), [released SecKey support](https://github.com/apple/swift-certificates/blob/1.21.0/Sources/X509/CertificatePrivateKey.swift), [released package manifest](https://github.com/apple/swift-certificates/blob/1.21.0/Package.swift), [Security identities](https://developer.apple.com/documentation/security/identities), [Apple identity persistence guidance](https://developer.apple.com/forums/thread/797509).

### State and Data Boundaries

A connection hello contains a fresh request ID, sanitized bounded display name and protocol version. Bind it to the actual TLS connection, authenticated certificate fingerprint and current session generation. An acceptance contains a request ID and protocol version; no private key or symmetric secret crosses the application protocol. Parse only bounded versioned packets from the expected connection. Malformed, oversized, replayed, duplicate hello and out-of-order messages fail closed. Before authorization, only the valid hello/control handshake is permitted; reject media commands and never disclose playback status or source metadata.

The receiver persists the approved phone fingerprint before sending acceptance; the phone persists the TV fingerprint after receiving acceptance and before reporting connected. A failed partial pairing must not be reported connected. A stale TV trust record after delivery failure is safe but occupies one bounded slot; revocation clears it. Do not overwrite a saved pin on the strength of a discovered name/TXT ID. A changed certificate after Keychain loss is a recoverable explicit forget/re-pair case.

Both TLS sides require a certificate and a supported key; first use deliberately accepts an unpinned certificate only into the application approval state. The TV can accept an unknown phone certificate for pending approval while keeping its command gate closed. Revoked peers have no saved trust and cannot issue commands until the user explicitly approves them again. For a remembered phone, successful TLS alone still requires a valid versioned hello before authorization. The phone waits for acceptance and authenticated status before enabling media commands; selecting a TV never auto-loads a source.

Phone states: searching, found, awaiting approval, saving trust, connected, declined, timed out, failed. TV states: ready, pending approval, saving trust, ready/playing. Cancellation and timeout resolve pending approval exactly once. A late Allow action cannot approve a different connection or replacement request. Unauthenticated pending requests expire promptly; cap concurrent unapproved connections and apply a bounded cooldown so a LAN requester cannot accumulate prompts or permanently monopolize pairing.

Keychain failure is a visible recoverable error, never a fallback to plaintext preferences or ephemeral automatic trust. Limit remembered peers to eight and pending approval to one, with a remove-device path when capacity is reached. Use generic errors that never include private keys or underlying media/session URLs. Public certificate fingerprints are identity metadata, but screenshots should still avoid unnecessary device identity and personal phone names.

## Implementation Units

### U1. Certificate identity, trust persistence and authenticated transport

- Goal: Create persistent local certificate identities and remembered peer pins, then authenticate connections through public Network TLS APIs.
- Files: Apps/SharedReceiver/PairingIdentity.swift and PairingStore.swift (new); Apps/SharedReceiver/SecureReceiverChannel.swift; Tests/AppleIntegrationTests/PairingStoreTests.swift and ReceiverTransportTests.swift; project.yml if new sources need registration.
- Interfaces: A local identity exposes SecIdentity and public certificate fingerprint; a trust record carries peer fingerprint and bounded display name. A store reads/saves/removes typed records and surfaces errors. SecureReceiverChannel obtains verified peer fingerprint from TLS metadata/verification and provides the reused bounded packet framing. Its legacy PSK initializer remains isolated for regression tests.
- Tests: identity/certificate-key match, Keychain round trip and relaunch, trust record isolation, malformed data, store failure, missing certificate, changed pin, known versus unknown peer, revoked peer, existing bounded frames. Prove unapproved/revoked connections cannot deliver commands. Complete a small real mutual-TLS identity proof before UI integration.
- Ownership: Shared transport/storage owner only. Do not edit browser or TV UI.

### U2. Approval gate on the mutual TLS channel

- Goal: Discover production V2 endpoints, request explicit TV approval and authorize only the corresponding certificate-authenticated connection.
- Files: Apps/SharedReceiver/PairingApproval.swift (new, name may be consolidated); Apps/SharedReceiver/ReceiverWire.swift for versioned handshake packets and V2 service; project.yml and Dependencies/Package.resolved for reviewed library pins; THIRD_PARTY_NOTICES.md for the new Apple libraries; Apps/iOS/Info.plist; Apps/tvOS/Info.plist; Tests/AppleIntegrationTests/PairingEnrollmentTests.swift.
- Interfaces: Observable value events expose discovered TV descriptors, pending request values and completion/failure; Network connection and identity references remain inside the enrollment boundary. Callbacks carry request/generation IDs and verified peer fingerprint. Explicit accept, decline, cancel and stop operations complete pending work once; authorization gates every command path, not just UI controls.
- Tests: reject, timeout, duplicate callback, stale accept, cancel, unexpected certificate, oversized/malformed hello/acceptance, wrong version/request ID, persistence failure, callback actor isolation; Keychain-backed identity persistence and certificate/key match; reject changed pinned certificates; TLS failure with missing identity; media commands/status before approval are rejected; duplicate hello cannot reset authorization or replace the approval target. Complete a small identity/TLS proof before integrating UI. Characterize lifecycle without requiring a nearby physical device for each negative test.
- Ownership: Enrollment owner only. Coordinate shared type names with U1 before edits.

### U3. Phone picker and remembered reconnection

- Goal: Replace code entry with select-TV and awaiting-approval UI, and reuse saved credentials.
- Files: Apps/iOS/Receiver/NativeReceiverModel.swift; Apps/iOS/Receiver/NativeReceiverView.swift; Tests/AppleIntegrationTests/NativeReceiverModelTests.swift; Tests/BrowserUITests/BrowserUITests.swift.
- Tests: fresh select requests approval; no media before authenticated status; remembered relaunch/reconnect; forgotten or revoked TV requires approval; duplicate names remain distinguishable without trusting names; private-source cleanup still clears ephemeral session state without storing source data in pairing records; cancellation leaves selected source recoverable.
- Ownership: Phone receiver owner only. Preserve Google Cast and browser behavior.

### U4. Receiver approval and useful idle presentation

- Goal: Show an accessible native approval prompt and remembered-device management without disrupting playback.
- Files: Apps/tvOS/ReceiverHost.swift; Apps/tvOS/OpenScreenTVApp.swift; optional small Apps/tvOS/PairingApprovalView.swift; Tests/TVIntegrationTests/ReceiverHostTests.swift; Tests/TVUITests/PairingUITests.swift.
- Tests: explicit Allow and Decline, focus defaults to safe action, timeout/stale request, pending approval during playback, trust updates preserve queue/players, individual revocation closes only matching certificate-authenticated connections and requires new approval, idle has no player, existing Multiview presentation/menus still pass.
- Ownership: TV receiver owner only. Keep player ownership separate from pairing and listener admission.

### U5. Integration evidence and documentation

- Goal: Prove the complete approved interaction and record actual limits.
- Files: Tests/AppleIntegrationTests/NativeReceiverHardwareTests.swift; Tests/TVUITests/PairingUITests.swift; docs/VERIFICATION.md; docs/ARCHITECTURE.md; docs/DEMO.md; docs/ROADMAP.md; docs/AUDIT.md; README.md.
- Tests: fresh iOS simulator to physical TV discovery, visible TV approval, authenticated status, fixture playback, disconnect/reconnect, app relaunch, second sender approval, revoke rejection. Record simulator and physical evidence separately. Do not publish pairing secrets in screenshots or fixtures.
- Ownership: Root owns cross-target builds, simulator/device execution, index and commits; independent review remains separate from feature implementation.

## Verification Contract

Use the installed XcodeBuildMCP workflow for Apple builds, tests, launches and screenshots. Regenerate the project through scripts/generate-project.py to retain reviewed package pins. Keep derived data external and serialize operations against the same simulator/device. Retain existing CastCore, iOS and TV test coverage; do not replace passing assertions merely to accommodate changed UI.

Run deterministic negative authorization tests before hardware happy paths. A simulator approval reducer test is not evidence of actual Bonjour/TLS discovery, and receiving authenticated status is not evidence that the physical TV displays video. Record these separately. Hardware testing is authorized by the user; no additional permission is required for this app's receiver tests.

## Definition of Done

- No code-entry field, displayed 32-character secret, or idle empty player remains in the ordinary product flow.
- Fresh selection requires an explicit action on the TV; declining, timing out and revoking prevent access.
- Relaunched paired clients reconnect through stored credentials and verified TLS status.
- Private keys and trust records remain Keychain-only at rest and are absent from public discovery/logs/demo artifacts.
- Queue and Multiview continue across approval, trust updates and individual revocation.
- Unit/integration/UI checks pass, physical evidence is recorded accurately, independent review addresses practical auth/lifecycle defects, and scoped changes are committed.
- This plan supersedes the manual-entry UX and memory-only pairing decision in KTD4 of docs/plans/2026-10-17-1301-feat-native-casting-browser-plan.md; it retains that plan's authenticated transport requirement and full receiver-parity roadmap.


## Execution record

- U1–U4 implementation complete; actual signed iOS identity/TLS/sender tests and native TV UI approval/playback checks pass. See VERIFICATION.md for exact runs and limits.
- Source review and five-lens simplification complete; stale approval-token, generic-device-label, TLS callback isolation and native focus findings corrected.
- U5 partially verified: iOS full regression 53 passed/one physical opt-in skip; final targeted approval/sender 15 passed; thirteen TV integrations and one TV UI passed.
- U5 remains blocked for cross-app TV Bonjour publication and physical V2 qualification. Issue 15 carries acceptance criteria. The currently unavailable physical TV has not received the new build; historical PSK evidence does not close this gate.
- No remote is configured; local commits retain implementation, licensing and verification. No push, PR or hosted CI result is claimed.
