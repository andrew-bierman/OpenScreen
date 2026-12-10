# Release candidate closeout

Evidence reviewed 2026-12-10 for the iPhone/iPad app and its Apple TV companion. Both release candidates are pending. The October archive and runtime results below retain their original scope.

## Platform candidate evidence

`project.yml` at source revision `8a9aa5c5b8ffaac7b22691ae0cb5a7bd44a62260` supplies the proposed identity for both candidates. The final source revision and build identity still need to be locked and verified from the actual archives. [XcodeGen project](../project.yml)

| Platform and proposed identity | Candidate archive, signing and export | Device qualification and next action |
| --- | --- | --- |
| iOS/iPadOS · OpenScreen · `org.openscreen.browser` · 0.1.0 (1) · iOS/iPadOS 18.0+ | No archive, executable digest or inspection receipt for the proposed revision was available. Project signing defaults to off. Actual candidate signing and export are unobserved. | Physical iPhone/iPad installation and the V2 native flow are pending. Andrew confirms the team, signing/install route and an eligible sender. The release coordinator then records the matched archive, digest or inspection receipt, signing/export results and physical pass for that build. |
| tvOS · OpenScreenTV · `org.openscreen.receiver` · 0.1.0 (1) · tvOS 18.0+ | No archive, executable digest or inspection receipt for the proposed revision was available. Project signing defaults to off. Actual candidate signing and export are unobserved. | Current receiver installation, reachability and V2 qualification are pending. Andrew confirms the team and signing/install route, wakes the known TV and confirms the trusted LAN. The release coordinator then records the matched receiver archive, digest or inspection receipt, signing/export results and physical pass for that build. |

The account review at `b5a746b0b67999bc62a4eda9a9a9fb9121eac24a` cites `openscreen-apple-readonly-20261020.json`. Under the proposed Bierman Collective LLC team, the Developer portal returned no exact App ID for either bundle ID. The App Store Connect search covered the name OpenScreen. Exact record reuse and matching profile/capability eligibility remain pending with the account coordinator. The receipt reports access to cloud-managed distribution. Andrew must confirm the team, permitted signing assets and install scope, and separately approve any required persistent account or provisioning change. Any local export must use the approved signing route. Reviewer distribution requires its own approval. [Account and signing review](release/APPROVAL-AND-HARDWARE.md)

### Unsigned archive baselines

The 2026-10-19 generic-device arm64 Release archives used version 0.1.0 (1) and the bundle IDs above. Signing was disabled and export and device installation were unrun for both baselines. The dated verification log is available in this checkout. The original archives and receipts below are outside it. The release coordinator needs read-only access to the original release evidence to verify the receipts or reuse an archive. [Verification log](VERIFICATION.md#unsigned-release-archives-2026-10-19)

| Source revision | iOS/iPadOS archive and result | tvOS archive and result | Original receipts |
| --- | --- | --- | --- |
| `b1d170b1cccf0da2bff5bfc12bf44b589b2e01a1` | `artifacts/release-20261019/OpenScreen.xcarchive`. Nine privacy manifests and ten notices, including GoogleCast. Earlier aggregate report flagged a missing app-owned collection key. | `artifacts/release-20261019/OpenScreenTV.xcarchive`. Six privacy manifests and seven notices, with no embedded third-party framework. Earlier aggregate report flagged the same missing key. | `artifacts/release-20261019/inspection.json` (executable SHA-256 and inventory) and `preserved-archive-and-report-hashes.json` in that directory. |
| `b33c4d195c80c914f7ddec2e776f04afd1f6111a` | `artifacts/release-b33c4d1/OpenScreen.xcarchive`. Corrected aggregate report retained Cast Device ID, Other Diagnostic Data and Product Interaction as unlinked and nontracking for Analytics and App Functionality. | `artifacts/release-b33c4d1/OpenScreenTV.xcarchive`. Corrected aggregate report was a valid blank page consistent with the receiver's independent inventory. | `artifacts/release-b33c4d1/inspection.json` (executable SHA-256 and inventory) and `artifacts/release-b33c4d1/privacy-report-verification.json` (source revision and PDF hashes). |

The release coordinator should inventory each final archive and regenerate the aggregate reports when candidate-specific evidence is required. Andrew owns the final privacy, SDK, export-compliance and age decisions. Use the platform-specific archive and behavior evidence in the privacy worksheet. [Privacy reconciliation](PRIVACY-RECONCILIATION.md)

## Bounded physical qualification

**2026-12-10 status.** The record review stopped at the first preflight gate. This Linux worktree has no Xcode, and the records contain no current stability clearance or reserved native Mac lane. The last documented TV attempt was the 2026-10-19 read-only `devicectl device info lockState` check. It stopped at CoreDevice error 1011, tunnel unavailable. This review reached no device check. Local Network, discovery, Decline/Allow, MP4, remembered reconnect, Forget and recovery are all pending for the proposed iOS/iPadOS and tvOS pair. [Verification log](VERIFICATION.md) · [Readiness preflight](READINESS.md#bounded-qualification-after-stability-clearance)

1. Andrew and the Mac/storage owner confirm stability clearance and reserve one native lane with no competing job. Check swap and memory pressure, internal free space above 15 GiB and SSD output capacity. Confirm authorized signing and installation for the matched pair, and availability of a physical iPhone or iPad on OS 18+. Wake the known Apple TV on the fixture Mac's trusted LAN and run one bounded read-only reachability check. If any prerequisite fails, retain the result and stop at that step.
2. Allow up to 15 minutes for the first pass. Open the receiver and sender, serve only the owned fixtures on the trusted LAN, and have the device owner handle the expected Local Network prompt. Open Nearby TVs and record discovery within 30 seconds. Stop if discovery fails. Select the TV, Decline once and verify approval and playback stay blocked. Retry, Allow and play the owned eight-second MP4. Check moving video, audio and Pause/Play.
3. Reconnect using remembered trust. Background the sender for 15 seconds and verify recovery without duplicate playback. Forget the TV and confirm that reconnect requires approval again. Stop on a crash or resource pressure, preserve logs and end the lane. Record the last attempted step, date, device/OS, both build identities and observed result. Leave trust, device enrollment and network/privacy settings intact. [Hardware walkthrough](release/APPROVAL-AND-HARDWARE.md) · [Reviewer walkthrough](REVIEWER.md)

## Separate capability evidence

Each current gate below applies to the proposed iOS/iPadOS sender and tvOS receiver pair above. After the first pass, the release coordinator runs the follow-ups using that same pair and records the actual builds, devices and receipts. Andrew owns approval of the external reviewer origin and companion install path.

| Capability | Historical evidence and scope | Current evidence still needed |
| --- | --- | --- |
| HLS | October fixture regressions and loopback checks passed. The 2026-10-18 longer receiver run passed with the corrected owned 320×180 HLS fixture on the earlier transport. | Verify the owned HLS playlist and segments on the matched native pair. External playback additionally needs an approved origin and reviewer-equivalent access. |
| Queue | The 2026-10-18 iOS simulator-to-physical-TV run checked Next and recovered the paused second item on the earlier transport (`test_sim_2026-10-18T06-38-30-193Z_pid45792_28870706.xcresult`). | Verify insertion, advance and remembered reconnect on the matched native pair. |
| Multiview | The 2026-10-18 physical tvOS 26.6 run covered four owned 320×180 streams, one selected audio source and TV remote navigation on the earlier transport (`test_device_2026-10-18T06-36-45-060Z_pid43776_3154881e.xcresult`). | Verify four visible tiles, audio selection and remote controls on the matched native pair before using this capability in final listing copy or captures. |

The historical runtime notes do not establish build numbers or a source revision for those exact receipts. The original result bundles named above are unavailable in this checkout. The release coordinator needs read-only access to those bundles and their build records to recover the exact historical identities. [Historical runtime results](VERIFICATION.md#physical-presentation-and-fixture-follow-up-2026-10-18)

## Completed baseline checks

- [x] Corrected b33c4d1 archives and Xcode aggregate privacy PDFs verified. Missing collection-key errors are gone; iOS retains three Cast categories, TV has a valid blank report consistent with no declared collection. Evidence: artifacts/release-b33c4d1/privacy-report-verification.json. Final SDK behavior/owner privacy-label approval remains separate.

- [x] Unsigned Release archives for both generic iOS and tvOS devices pass at b1d170b. Both are arm64 with expected icons/privacy/license resources and no test bundles. Inventory and binary hashes: artifacts/release-20261019/inspection.json.

- [x] Reviewer guide covers setup, original owned MP4/HLS samples, first approval, Decline/expiry, reconnect, Forget, single/queue/four-tile playback, recovery and evidence limits. Independent review checked UI labels.
- [x] Fresh TV simulator regression before packaging-only changes: 14 passed, 0 failed, 1 coordinated-external-sender test explicitly skipped. No current hardware discovery claim. Exact bundle in VERIFICATION.md.
- [x] Four HLS fixture regressions pass. Reviewer fixture endpoints return expected statuses and content types.
- [x] App source audit identifies app-local UserDefaults in BrowserLibrary. Added iOS required-reason CA92.1 manifest; tvOS own-code manifest contains no required-reason API categories. Both plists validate and generated resource phases include them.
- [x] Existing pairing/filter/browser notices and original license are now resource inputs; added unmodified pinned Cast-wrapper and GTMSessionFetcher license texts. Generated resource phases verified. Final archive contents remain a separate check.
- [x] Installed/built Info.plist service strings agree with actual V2 service; iOS Local Network description and ATS media/web exceptions are explicit. No speculative multicast entitlement added.
- [x] Both targets use deployment 18.0 and version 0.1.0/build 1. DEBUG fixture URL/explicit TV port are compilation guarded. No production manual-port bypass introduced.
- [x] Read-only signing inventory: one Apple Development identity, no local Apple Distribution identity. Project intentionally has empty team/signing disabled by default; device/distribution overrides are not credentials.
- [x] Bundled debug GoogleCast.framework contains its own privacy manifest. It declares device ID, diagnostic and interaction data; final privacy-label review cannot assume Data Not Collected merely because app logging is disabled.
- [x] Store description/privacy/support text drafted in STORE-MATERIALS-DRAFT.md, with unresolved owner fields explicitly marked.

## Open release gates from the October audit

- [ ] Cross-app TV simulator discovery fails on a fresh launch. Host registration stays pending, with no actionable permission prompt. Apple TN3179 excludes tvOS privacy prompts and simulator privacy qualification; do not request a blind permission reset.
- [ ] The October CoreDevice check could not reach the paired Apple TV (error 1011, tunnel unavailable). A new reachability result is pending the preflight above.
- [x] App icon packaging gap fixed using the existing original mark. iOS and tvOS catalogs passed device-platform actool compilation at deployment 18.0 with no warnings/errors; project icon settings added. Unsigned Release archive resource inspection passes; signed export/store validation remains unrun. Reproduce using scripts/generate-app-icons.swift; local compiler evidence is in .build/icon-check/.
- [ ] Native-resolution draft captures now exist for iPhone (1206×2622), iPad (2064×2752) and TV (3840×2160) under artifacts/release-screenshots and artifacts/release-tv-evidence. Visually inspected; still need final candidate capture/selection, playback states and removal of the iPad app-return breadcrumb. Original JPEG thumbnails must not be upscaled.
- [ ] Final name clearance, bundle-ID ownership, support contact/URLs, privacy URL, copyright and store metadata decisions are missing.
- [ ] External reviewer sample delivery and companion receiver distribution path are missing. Current instructions require local developer fixtures.

## Additional qualification and store gates

- [ ] Device/distribution signing, export and store validation remain unrun. Unsigned archive success does not qualify installation or distribution.
- [ ] Current V2 physical phone/tablet → physical TV discovery, permission, Allow/Decline, remembered reconnect/phone relaunch and background/foreground recovery.
- [ ] Two approved controllers with selective revocation during actual queue/Multiview playback while the other continues controlling.
- [ ] Physical AirPlay and Google Cast playback/reconnect for the routes currently exposed in the chooser.
- [ ] Physical accessibility/VoiceOver, large text and iPad resizing; sustained/high-resolution Multiview capacity. Do not promise HD/4K or hours of playback.
- [ ] Sender malformed-response and injected Keychain-write-failure negative tests remain gaps from AUDIT.md. Existing receiver negatives do not substitute.
- [ ] Export-compliance and age-rating questionnaires, SDK/legal clearance, hosted CI, external TestFlight/App Review validation.

## Shortest execution order

Confirm signing and installation scope, clear the native preflight and qualify the pair. The release coordinator records each candidate receipt and completes the applicable capability follow-ups. The listing owner can then capture native-resolution evidence for the qualified iPhone, iPad and Apple TV builds using verified playback states. External reviewer access requires approved media hosting and companion installation or distribution. See the [release readiness index](READINESS.md) and [listing draft](STORE-MATERIALS-DRAFT.md).
