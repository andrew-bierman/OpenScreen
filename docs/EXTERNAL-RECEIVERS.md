# External Receiver Protocol Engines (Roku ECP/DIAL & Samsung Tizen)

`CastCore` includes pure Swift 6 protocol engines for discovering and controlling external LAN TV receivers without relying on unverified third-party SDKs or hosted cloud relays.

## Modules

| Module | Scope |
| --- | --- |
| `Sources/CastCore/ExternalReceiverDiscovery.swift` | SSDP `M-SEARCH` builder (`roku:ecp`, DIAL, Samsung Remote, `ssdp:all`), bounded SSDP response & DIAL `Application-URL` parser, strict local-network SSRF host guard, and unified `ExternalReceiverDevice`. |
| `Sources/CastCore/RokuECPProtocol.swift` | Bounded Roku `/query/device-info` XML parser with XXE/`DOCTYPE` rejection, `/launch/<channelID>` and PlayOnRoku (`15985`) URL builders, and all 16 `/keypress/<key>` remote paths. |
| `Sources/CastCore/SamsungTizenProtocol.swift` | Samsung `/api/v2/` REST descriptor parser, `wss://` (port 8002) WebSocket pairing URL & `ms.channel.connect` builder, redacted `SamsungPairingToken`, and `ms.channel.emit` media launch payload builder. |

## Security & Privacy Boundaries

1. **Strict Local-Network SSRF Guard (`ExternalReceiverDiscovery.isLocalNetworkHost`)**:
   - Allows only numeric RFC 1918 (`10.0.0.0/8`, `172.16.0.0/12`, `192.168.0.0/16`), RFC 3927 IPv4 link-local (`169.254.1.0`–`169.254.254.255`), IPv6 link-local (`fe80::/10`), and IPv6 ULA (`fc00::/7`) targets.
   - Rejects public IPs, arbitrary DNS names, loopback (`127.0.0.0/8`, `::1`), unspecified (`0.0.0.0`, `::`), cloud metadata endpoints (`169.254.169.254`, `169.254.170.2`), embedded URL credentials, and non-HTTP(S) schemes.
2. **XML Hardening (`RokuECPProtocol`)**:
   - Rejects payloads exceeding 128 KiB, nesting deeper than 16 elements, any `<!DOCTYPE` / `<!ENTITY` declarations, and unknown custom XML entities.
3. **Private-Media Isolation**:
   - `RokuECPProtocol.playOnRokuURL` and `SamsungTizenProtocol.buildMediaLaunchPayload` explicitly throw `privateMediaBlocked` when `candidate.isPrivate == true`.
4. **Transport Security (`SamsungTizenProtocol`)**:
   - Remote pairing defaults to TLS (`wss://` port 8002); legacy cleartext `ws://` (port 8001) requires explicit `.legacyInsecureOptIn`.
   - `buildMediaLaunchPayload` enforces `.tls` and rejects `.legacyInsecureOptIn` with `insecureTransportNotAllowed`.
5. **Secret Redaction**:
   - `RokuDeviceInfo` redacts `serialNumber`, `SamsungDeviceDescriptor` redacts `wifiMac`, and `SamsungPairingToken` redacts `token` in both `description` and `debugDescription`.

## Receiver Capability Matrix

| Receiver Family | Discovery | Pairing / Auth | Media Formats | Private Media Export | Hardware Qualification Status |
| --- | --- | --- | --- | --- | --- |
| **OpenScreen Apple TV** | Bonjour `_openscreen2._tcp` | mTLS + on-TV approval | HLS, Progressive | Isolated | Open (`docs/issues/01-apple-hardware.md`) |
| **Roku ECP / DIAL** | SSDP `roku:ecp` / DIAL | Local LAN ECP | HLS, MP4, DASH (channel-dependent) | Blocked (`privateMediaBlocked`) | Open (`docs/issues/04-roku.md`) |
| **Samsung Tizen** | SSDP / SmartView `/api/v2/` | `wss://:8002` + `SamsungPairingToken` | HLS, MP4, DASH (AVPlay) | Blocked (`privateMediaBlocked`) | Open (`docs/issues/06-samsung.md`) |
| **Web Receiver** | Local WS / Session ID | Explicit pairing | HLS, Progressive | Isolated | Browser-smoke verified |

## Scope Boundaries

This milestone adds pure Swift 6 `CastCore` protocol engines and deterministic unit tests (`Tests/CastCoreTests/ExternalReceiverProtocolTests.swift`). Physical hardware validation gates and Roku/Tizen receiver store distribution requirements in `docs/COMPATIBILITY.md`, `docs/issues/04-roku.md`, and `docs/issues/06-samsung.md` remain open until real-device tests pass.
