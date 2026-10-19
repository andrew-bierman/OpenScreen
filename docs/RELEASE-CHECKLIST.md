# Release candidate closeout

Audited 2026-10-19. Goal: qualify the current iPhone/iPad + companion Apple TV scope without adding features. **Not release-ready yet.** A local debug demo is not a release archive. Nothing has been submitted or published.

## Completed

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

## Failing or missing now

- [ ] Cross-app TV simulator discovery fails on a fresh launch. Host registration stays pending, with no actionable permission prompt. Apple TN3179 excludes tvOS privacy prompts and simulator privacy qualification; do not request a blind permission reset.
- [ ] Physical Apple TV is paired but currently unreachable to CoreDevice (error 1011, tunnel unavailable). Wake/confirm same local network before another bounded status check; do not unpair.
- [x] App icon packaging gap fixed using the existing original mark. iOS and tvOS catalogs passed device-platform actool compilation at deployment 18.0 with no warnings/errors; project icon settings added. Unsigned Release archive resource inspection passes; signed export/store validation remains unrun. Reproduce using scripts/generate-app-icons.swift; local compiler evidence is in .build/icon-check/.
- [ ] Native-resolution draft captures now exist for iPhone (1206×2622), iPad (2064×2752) and TV (3840×2160) under artifacts/release-screenshots and artifacts/release-tv-evidence. Visually inspected; still need final candidate capture/selection, playback states and removal of the iPad app-return breadcrumb. Original JPEG thumbnails must not be upscaled.
- [ ] Final name clearance, bundle-ID ownership, support contact/URLs, privacy URL, copyright and store metadata decisions are missing.
- [ ] External reviewer sample delivery and companion receiver distribution path are missing. Current instructions require local developer fixtures.

## Never run or not established — not failures disguised as passes

- [ ] Device/distribution signing, export and store validation remain unrun. Unsigned archive success does not qualify installation or distribution.
- [ ] Current V2 physical phone/tablet → physical TV discovery, permission, Allow/Decline, remembered reconnect/phone relaunch and background/foreground recovery.
- [ ] Two approved controllers with selective revocation during actual queue/Multiview playback while the other continues controlling.
- [ ] Physical AirPlay and Google Cast playback/reconnect for the routes currently exposed in the chooser.
- [ ] Physical accessibility/VoiceOver, large text and iPad resizing; sustained/high-resolution Multiview capacity. Do not promise HD/4K or hours of playback.
- [ ] Sender malformed-response and injected Keychain-write-failure negative tests remain gaps from AUDIT.md. Existing receiver negatives do not substitute.
- [ ] Export-compliance and age-rating questionnaires, SDK/legal clearance, hosted CI, external TestFlight/App Review validation.

## Shortest execution order

1. Finish and validate privacy/license/icon resources; preserve runtime behavior. Review this diff independently.
2. After Miradita cleanup/build work releases the shared Mini, recheck internal and SSD headroom and active xcodebuild processes. Run Release builds/archives with explicit SSD DerivedData, package cache, result/log/archive paths. Do not create profiles or use allowProvisioningUpdates without separate authorization. First unsigned Release builds qualify compilation only; distribution signing remains separate.
3. When TV is reachable, run the existing opt-in V2 hardware test and TV remote walkthrough against owned LAN fixtures. Then use an available physical iPad specifically for iOS permission/network/background checks. Do not ask for hardware to rerun simulator-only checks.
4. Capture native-resolution candidate screenshots and reconcile archive privacy/SDK notices. Owner supplies final identity, contacts, URLs and export/age answers; provision nothing implicitly.
5. Freeze a reviewed revision and record exact build/test evidence. Only then call it a release candidate. Publication/submission remains out of scope.

If same-day hardware/signing/metadata gates cannot close, the honest deliverable is a reviewed local development candidate plus explicit blocked gates, not an App Store-ready release.
