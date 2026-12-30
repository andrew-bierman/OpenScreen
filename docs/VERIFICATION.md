# Verification record

Environment: Xcode 26.5 (17F42), Swift 6.3.2, iOS/tvOS 26.5 simulators, deployment baseline18. Original synthetic H264/AAC fixtures are served by the local fixture script. No private account, hosted relay or proprietary media is used.

## Earlier milestone evidence by boundary

The following counts describe the earlier transport/milestone. Current certificate approval results are recorded separately below; historical playback evidence does not qualify the changed pairing protocol.

| Check | Evidence | Meaning / limit |
|---|---|---|
| Shared core | Five Swift Testing contracts pass | Candidate URL/identity, queue failure/end, HLS variants/live classification, capability/redaction/command validation |
| Filter conversion | Three Rust tests pass; byte-identical generation check passes | Ordering, unsupported-scriptlet reporting, deterministic trigger sets; source manifest has exact pins/hashes |
| Actual production WebKit bundle | 136,151 rules compile on iOS26.5 simulator | Not a claim every upstream ABP feature works or every player is compatible |
| Browser integration | Actual WebKit tests, final results below | Cross-origin/dynamic discovery, signed identity, srcdoc, desktop, privacy, blocking/recovery paired with video |
| Native phone player | HLS/MP4 decode/seek/progress and queue-end tests pass | Simulator decoder evidence, not physical AirPlay |
| Source failure | Broken and expired fixtures fail while preserving queue | No authenticated-source or codec-universal guarantee |
| Receiver transport | Ten tests pass, including five real-wire malformed/partial packet tests | Actual authenticated network transport on simulator, not cross-device discovery qualification |
| tvOS host | Thirteen simulator integration tests and one actual TV UI test pass | Authenticated expiry/rotation/revocation; queue identity/end/retry/remove; real broken/expired failures and recovery |
| Native UI flow | Two iPhone UI tests pass | Browser discovery → destination choice → Now Playing, plus private tab controls |
| Physical iPhone / AirPlay | Not run | No connected physical iPhone; AirPlay and phone backgrounding remain open |
| Physical Apple TV native route | Earlier SD fixture checks passed; see dated results below | Earlier PSK transport only; changed certificate approval flow requires its own hardware evidence |
| Broader TV families | Not implemented/tested | See compatibility matrix and focused issue briefs |
| Hosted CI | Active on [`andrew-bierman/OpenScreen`](https://github.com/andrew-bierman/OpenScreen) (`ci.yml`, `e2e.yml`, `coordinated-playback.yml`, `release.yml`, `testflight.yml`) | `e2e.yml` and `coordinated-playback.yml` have passed on `main` (e.g. runs `50510527727` and `50510527747`); open release work is tracked in [#15](https://github.com/andrew-bierman/OpenScreen/issues/15) |

## Hosted CI workflows (`andrew-bierman/OpenScreen`)

The repository is hosted publicly on GitHub at [`andrew-bierman/OpenScreen`](https://github.com/andrew-bierman/OpenScreen) with these main GitHub Actions workflows under `.github/workflows/`:

- `ci.yml` (**Native validation**): runs core Swift/Rust/filter checks and iOS/tvOS simulator validation on `main` pushes (ignoring `**.md` and `docs/**` changes) and on `workflow_dispatch`. Pull requests run only the Linux checks and skip `core` and `apple`.
- `e2e.yml` (**E2E**): runs end-to-end simulator checks on `main` pushes (ignoring `**.md` and `docs/**` changes) and on `workflow_dispatch` (passed on `main` in run `50510527727`). The `e2e` job runs `scripts/e2e --lane core` on an iPhone and an Apple TV. The `layouts` job runs `scripts/e2e --lane layouts` on an iPad and a small iPhone. Pull requests skip both, so start them on the branch by hand before merging. Each needs an exact pass count with no skip, and keeps its result bundles as artifacts for seven days.
- `coordinated-playback.yml` (**Coordinated simulator playback**): runs one journey on an iPhone and an Apple TV simulator: approval, playback controls, skipping, subtitles, the TV queue, Multiview, stopping, reconnecting, and a declined request after forgetting the TV. It needs exactly one pass and no skip on each device. It runs on `main` pushes (ignoring `**.md` and `docs/**`), on `workflow_dispatch`, and on pull requests that change Apple paths; other pull requests skip it (an earlier, shorter journey passed on `main` at `7a1a169` in run `50510527747`). [Run 51977858377](https://github.com/andrew-bierman/OpenScreen/actions/runs/51977858377) passed the whole journey on revision `57c88be` (iOS 26.4.1, one pass per device, no skips).
- `release.yml` (**Release**): builds and publishes a GitHub Release for a `v*` tag. The tags `version.yml` makes do not start it; run it by hand on a tag (`gh workflow run release.yml --ref vX.Y.Z`).
- `testflight.yml` (**TestFlight Release**): archives and uploads iOS/tvOS builds to TestFlight via App Store Connect API signing. `version.yml` starts it on each new version tag when the apps changed, and it refuses to run on a branch; ASC/signing and hardware qualification remain tracked in [#15](https://github.com/andrew-bierman/OpenScreen/issues/15).

## Failures found and corrected

Runtime checks exposed missing generated-project resource copying, a navigation delegate signature mismatch, an unsafe ready-port assumption (`NWListener.port` was zero before ready), rejected embedded srcdoc navigation and two test-harness lifecycle races. Corrections preserve real media, blocking and authentication assertions; no failing case was skipped or replaced with a mock result. Pairing expiry was corrected to stop new admissions while preserving already authenticated playback. Stale channel callbacks are rejected after rotation/reconnection. Audit regressions also corrected failed-navigation/cached-document discovery identity and the tvOS media ATS policy.

Negative wrong-secret tests deliberately produce system TLS decryption-error diagnostics. These are expected rejection evidence; test status, not log keyword counts, determines pass/fail. App diagnostics never print source URLs, packet contents, pairing secrets or raw underlying errors. System AVFoundation/WebKit diagnostics can include framework details outside app logging control; do not publish captures from private sessions.

## Reproduction

1. `python3 scripts/generate-project.py` (preserves reviewed package pins).
2. `python3 scripts/serve-fixtures.py` and keep it running for integration/UI tests.
3. `swift test --scratch-path .build`.
4. `cargo +1.90.0 test --locked --manifest-path Tools/filters/Cargo.toml` and `python3 Tools/filters/generate.py --check`.
5. Run OpenScreen and OpenScreenTV test schemes with explicit simulator destinations, repository-local derived data and ad-hoc signing (`CODE_SIGNING_ALLOWED=YES CODE_SIGN_IDENTITY=-`) for Keychain access. See DEMO.md and CI workflow.

The run used separate iOS and tvOS DerivedData paths. Test result bundles/screenshot attachments remain local and are not source artifacts. Screenshots of pairing codes must not be published.

## Physical acceptance still required

Record phone/TV models, OS, source fixture, build revision and route used. Prove visible output, HLS/progressive compatibility, seek/live behavior, natural queue progression, source expiry, network interruption/reconnect, local-network denial and phone lock/background duration. Test AirPlay separately from native receiver ownership. Check VoiceOver, Dynamic Type, iPad split view, private screenshots/restoration and long sessions before release. A passing simulator suite does not close any physical gate.

## Initial milestone run results (historical)

- Final integrated iOS run: 29 passed, 0 failed, 0 skipped (iOS26.5 simulator). Includes maintained DuckDuckGo cleanup with full pinned settings, delayed video recovery and protection off/on, real Bonjour/TLS durable sender/private cleanup, existing browser/player/transport and two UI flows.
- After receiver Form grouping/format cleanup, the two iOS UI tests pass again.
- Final tvOS integration run: 13 passed, 0 failed, 0 skipped. Four actual streams advance, audio focus/removal/expanded-grid commands work, failed tile retry stays independent, code expiry preserves tiles, revoke releases every player, and queue completion reconciles on Multiview exit.
- Actual tvOS UI test: 1 passed, 0 failed, 0 skipped. Reads the displayed code, authenticates over Bonjour/TLS, adds four live HLS tiles, checks Playing status across audio selection/expand/restore, confirms controls and captures a screenshot attachment.
- Transport tests: all ten now pass within the full iOS run; no overlap is counted again.
- Shared core: 5 passed. Converter: 3 passed; byte-identical filter-bundle regeneration passed.
- Official uBO core reference: 3 behavior groups pass (Node reports four records including the parent); development tool only.
- DuckDuckGo selected-feature/config/license build reproduces the bundled bytes; full production-config browser test passes. The earlier isolated upstream probe also passed two tests.
- These are simulator/local-tool results only. No hardware or hosted-CI result is claimed. Four small simulator streams do not qualify four high-resolution streams on a physical TV.
- Independent review confirmed two P2 findings; both were fixed and covered by regressions. See AUDIT.md for scope and remaining gaps. The corrected connection-refusal fixture fails on the original browser code and passes with the fix; an initial browser-restricted-port fixture was replaced because it did not reach the intended callback.

## Local result bundle identifiers

- Full iOS: `test_sim_2026-10-17T19-33-39-177Z_pid45551_af0009a8.xcresult`.
- tvOS: `test_sim_2026-10-17T19-35-56-939Z_pid47366_973b23a1.xcresult`.
- Isolated transport: `test_sim_2026-10-17T19-36-33-783Z_pid47882_7feb3ae3.xcresult`.

The transport follow-up uses separate DerivedData to avoid stale incremental test enumeration. A prior run enumerated only the original five tests and was not counted as new coverage. Partial-frame cases close the raw authenticated peer after content processing; the receiver must disconnect without delivering a partial packet. They do not prove an indefinite stalled-peer timeout after authentication.

## Multiview/library milestone result bundles

- Full iOS29: `test_sim_2026-10-17T19-59-27-543Z_pid71615_4c629a28.xcresult`.
- tvOS integration13: `test_sim_2026-10-17T19-59-28-610Z_pid71650_9dcc6185.xcresult`.
- TV UI1: `test_sim_2026-10-17T20-06-58-486Z_pid83501_20c74d26.xcresult`.
- iOS UI2 after Form cleanup: `test_sim_2026-10-17T20-05-33-536Z_pid82554_3e4789b9.xcresult`.

The queue-exit test failed before reconciliation (First remained selected instead of Next), then passed with the fix. Private receiver state is now tracked independently of the dismissed source sheet; its real sender-model test asserts connection/status cleanup. The first attempted private test run stopped at a missing regenerated-project source reference, so that compile failure is not counted as a reproduced privacy failure.

A manual simulator demo also drove the authenticated native TV protocol from a local reference client and displayed four owned live streams. This is distinct from a physical iPhone-to-TV test. The actual UI test supplies the stronger automated rendering/lifecycle evidence. All demo secrets stayed local and are excluded from source/artifact publication.


The TV UI characterization also passed with the earlier VideoPlayer tile surface. A momentary manual-demo pause was observed but not deterministically reproduced by that comparison; no confirmed VideoPlayer defect is claimed. AVPlayerLayer was retained for explicit session-owned rendering and shared grid controls. Both surface runs exercised real UI/receiver commands; neither proves sustained physical playback.


## Official Cast sender follow-up

- Full integrated iOS run: 36 passed, 0 failed, 0 skipped on iOS26.5 simulator. This includes six new real-SDK builder/options/logger/disconnected-state tests and one new source-to-Cast UI flow, alongside the previous 29 tests.
- Result: `test_sim_2026-10-17T20-21-03-287Z_pid92114_2b834995.xcresult`. UI attachments include the protected browser, native playback, private browser and disconnected official Cast source sheet.
- Unsigned generic iPhone arm64 build passed: `build_device_2026-10-17T20-22-10-402Z_pid93242_f3d9aaee.log`. This is a device-architecture compile/link check, not installation or hardware playback.
- The functional integration initially failed Swift 6 delegate isolation checks, then framework linkage. The official binary module map omits a self-link directive; explicit inherited `-framework GoogleCast` flags on app and direct-import test target resolve the latter. Merely importing its Swift wrapper did not resolve it. No failed build is counted as runtime evidence.
- Manual simulator screenshot inspection confirms the browser with the official top-level Cast button. The disconnected source-sheet route is automated; connected SDK mini/expanded controls are not visually qualified without a receiver.
- No physical Cast playback, request callback ordering, single-load-to-queue insertion, suspend/resume, restoration/storage, signed-URL retention or live/codec/CORS compatibility is claimed. Private sources remain rejected. Hardware gates stay open in issue03.


## Physical Apple TV qualification, 2026-10-17

The user authorized the physical Apple TV. A development-signed OpenScreenTV build installed and launched on tvOS26.6. The four-live-stream TV UI test passed over LAN fixtures: authenticated Bonjour/TLS, four Playing statuses, exactly one audio source, focus/expand/restore and exit commands. Result: `test_device_2026-10-17T23-59-53-769Z_pid83857_f417e596.xcresult`. Personal device identifiers, signing settings, LAN addresses and pairing secrets remain outside the repository.

The first screenshot showed only one small captured video image despite four Playing statuses. This does not yet qualify four visible videos: player state alone does not prove AVPlayerLayer presentation. A second capture after two seconds showed the same symptom. A third physical run passed added assertions for four ready AVPlayerLayers with valid bounds (828×119.5 logical points each) before expansion and after restore. The capture symptom remains unresolved; these assertions do not independently prove all four images are visible on the TV. Physical iOS sender, background endurance, high-resolution decoder capacity and Google Cast remain separate evidence gates.

Layer-readiness result: `test_device_2026-10-18T00-03-31-714Z_pid88976_f2ba7c56.xcresult`; settled-only characterization: `test_device_2026-10-18T00-01-38-565Z_pid85886_f8d477a8.xcresult`. Both pass the same control path; repeated runs are not counted as distinct test coverage. Diagnostic bounds/readiness attachments contain no media URLs or pairing secrets.

An opt-in iOS simulator-to-physical-TV test now compiles. Its no-code run correctly skips (0 passed, 0 failed, 1 skipped), result `test_sim_2026-10-18T00-02-57-842Z_pid87640_f150995f.xcresult`. Supplying a current TV code is required before this path can be claimed as exercised. It covers receiver playback time, pause/resume, queue Next and four live views; it does not qualify a physical iPhone.


## Physical presentation and fixture follow-up, 2026-10-18

The iOS simulator sender passed against the physical Apple TV using production Bonjour/TLS and NativeReceiverModel: MP4 time advancement, pause/resume, queue insertion/Next, four live sources, one selected audio track, expand/restore/exit and acknowledged stop. Result: `test_sim_2026-10-18T06-26-07-903Z_pid35561_baa884a1.xcresult`. This is simulator-to-hardware evidence, not a physical-iPhone test. Xcode Devices captured the pairing screen; Vision read it locally into an ignored ephemeral file, never source or printed logs.

The measured 119.5-point video height explained the tiny aspect-fit presentation. Active Multiview now dedicates its root to playback and uses one native menu per tile. Video surfaces measure 828×255 points, preserve aspect fit and exceed a 250-point regression threshold. Pairing controls return on Exit; all per-tile actions remain in the native menu. Direct Xcode Devices screenshots show four separate images, and a settled capture shows all four Playing with different decoded frame counters. Thus the initial XCTest capture is not adequate evidence of missing display output. It is retained as a capture discrepancy, not a confirmed AVPlayerLayer defect.

The longer physical run exposed a real fixture error: the sliding HLS playlist changed discontinuity identity for overlapping media and retained only six seconds against its nine-second minimum. The repaired fixture has a two-second target, twenty-second window, stable discontinuity numbering, and absolute segment identities. Four deterministic regressions failed before the correction and pass afterward across 100 reload sequences. See RFC8216 §6.2.2 and `Tests/Fixtures/test_live_playlist.py`; CI now runs them.

Final physical UI result: `test_device_2026-10-18T06-36-45-060Z_pid43776_3154881e.xcresult`, 1 passed, 0 failed, 0 skipped. In addition to the protocol commands, actual TV remote Select/Down navigation selects audio through the native menu, enters fullscreen and returns to grid. Four ready layers pass pre/post checks. Eight two-second intervals require connection, newer status receipts, exactly four Playing tiles and no stale cached-status substitution. The pre-fix longer run failed on buffering; fixture correction resolves that observed stall in this bounded run.

Full iOS regression result: `test_sim_2026-10-18T06-32-21-421Z_pid39223_1fdcc8e1.xcresult`, 36 passed, 0 failed, 1 explicitly skipped opt-in hardware test. That opt-in path is exercised separately above. Initial menu-test attempts exposed harness issues (tap unavailable on tvOS, focus reported on a menu child and native menu rows represented as cells), not confirmed product failures. One failed navigation run was terminated after diagnostic capture; no incomplete/failed run is counted as passing evidence.

All simultaneous streams here use the owned 320×180 H264/AAC fixture. A 4K screen capture does not qualify four HD/4K inputs, hours of playback, physical-phone backgrounding or other receiver families. Local presentation images remain in ignored build evidence and contain no pairing codes.

Final simulator-to-physical-TV reconnect result: `test_sim_2026-10-18T06-38-30-193Z_pid45792_28870706.xcresult`, 1 passed, 0 failed, 0 skipped. After pausing the second queued item, local pairing/status is cleared and a fresh authenticated connection recovers the same receiver item ID, two-item queue and paused position within 0.25 seconds. Explicit Play then advances receiver time; reconnect does not reload the selected source. The remainder of the queue/Multiview/stop flow also passes against the updated receiver and corrected fixture.

## Nearby TV approval update (2026-10-18)

The production flow now discovers a V2 Bonjour receiver, requests Allow on the TV, and remembers peer certificate fingerprints in Keychain. No manual 32-character entry is part of this flow; PSK paths remain explicit legacy regression helpers. Idle TV presentation omits VideoPlayer until there is media.

The three in-memory trust tests passed after unnecessary direct package dependencies were removed from the app-hosted test target while Crypto 5.0.1 was still resolved. The separately run signed-simulator identity/trust persistence test also passed with `CODE_SIGNING_ALLOWED=YES CODE_SIGN_IDENTITY=-`. Fully unsigned simulator hosts cannot qualify Keychain identity storage. The expanded approval security suite and physical new-flow checks were still pending when this entry was written; append their actual result bundles before claiming those gates passed.

An earlier X509 package-product linker failure exactly matched Swift Crypto upstream issue 435: an empty dynamically packaged Crypto re-export module had no framework binary. Crypto 4.5.2 includes the upstream module-anchor fix. The already passing iOS test result predates that version pin and is not attributed to it. See Research/pairing-library-assessment.md for exact revisions and upstream evidence.

Earlier physical fixture playback, Multiview and reconnect results above used the prior secret-based transport. They establish earlier receiver behavior only. Fresh Allow/Decline, persisted mutual-TLS reconnection, per-phone revocation and playback through the new protocol still require a separate physical-TV result.


Current signed iOS simulator regression: `test_sim_2026-10-18T20-25-44-275Z_pid64950_ceebcb11.xcresult`, **53 passed, 0 failed, 1 explicitly skipped hardware test**. This includes actual mutual-TLS approval/denial/expiry/revocation/stale-token/wrong-pin checks, Keychain identity and trust reload, the production sender model's Bonjour → Allow → remembered reconnect without autoplay, browser/player/legacy transport regressions, and the new no-code nearby-TV picker UI flow. A raw missing-client-certificate rejection test was added afterward and is recorded separately below. Expected TLS rejection diagnostics are not test failures.

The first actual TLS run exposed an inherited-main-actor verification closure invoked on the private verification queue; marking that callback Sendable fixed the runtime trap. The wrong-pin test then exposed Network.framework's TLS waiting state; it now disconnects immediately rather than waiting for the general handshake deadline. The successful full regression includes both corrections.

Physical new-flow validation could not start: Xcode device discovery reported the previously authorized Apple TV disconnected, and the explicit tvOS destination was unavailable. No physical approval result is claimed. The earlier physical playback/reconnect results remain valid only for the earlier protocol. A tvOS simulator visual check shows the new idle instructions with no code, VideoPlayer or activity indicator; its UI approval/playback result is recorded separately when complete.

Final approval/sender follow-up: `test_sim_2026-10-18T20-28-19-436Z_pid67545_9b43ba8a.xcresult`, **15 passed, 0 failed, 0 skipped**. Includes the raw TLS client without a certificate: it reaches the fixture server certificate but receives no approval/playback data and cannot create pending trust or execute commands. The complete approval suite and both sender-model tests pass after the final disconnected-status presentation change.

TV simulator follow-up: the full scheme passed all **13 playback/receiver integration tests** before the UI runner timed out at Bonjour discovery (`test_sim_2026-10-18T20-29-55-815Z_pid69118_39c6e238.log`). This failed UI attempt is not approval evidence. The TV UI sender uses an ephemeral test-only certificate; production app and phone identities remain Keychain-backed, whose persistence is tested in the app-hosted suite. Earlier attempts to use Keychain from the prebuilt simulator UI runner failed with missing entitlements; the unsuccessful signing experiment was removed rather than adding a production storage fallback.


Cross-simulator V2 discovery attempt: the production iOS sender could not find the running tvOS simulator receiver (`test_sim_2026-10-18T20-33-43-913Z_pid73748_ea3b337a.xcresult`). Host-side DNS-SD browsing also saw no V2 advertisement, although the TV process had a bound TCP listener. Therefore the UI runner was not established as the sole cause, and cross-app TV discovery remains unresolved. Listener readiness is now distinguished from Bonjour registration; failed publication displays a recovery message and Retry restarts networking without resetting players.

For deterministic TV UI coverage, a DEBUG-only launch argument selects a test listener port. The UI sender connects over localhost with an ephemeral certificate and still requires mutual TLS, response-to-actual-certificate matching and explicit remote Allow. This isolates approval, native focus, video rendering and controls from discovery; it is deliberately **not** Bonjour or physical-device evidence. Production builds retain automatic port selection and Bonjour discovery, with no manual address/port entry exposed to users.

Final publication-state and approval/sender regression: `test_sim_2026-10-18T20-36-41-834Z_pid76499_1c0604aa.xcresult`, **15 passed, 0 failed, 0 skipped**. The actual iOS-hosted Bonjour model test additionally verifies service registration, separating advertisement from a merely bound listener. Outstanding cross-app discovery and physical qualification are tracked in issue 15.


Final TV UI result: `test_sim_2026-10-18T20-44-56-139Z_pid81047_81154875.xcresult`, **1 passed, 0 failed, 0 skipped** (68.9 seconds). The DEBUG localhost route proves actual mutual TLS and explicit approval, native initial **Decline** focus, four VideoReady surfaces with size bounds, live fresh status over sixteen seconds, native audio/fullscreen/grid controls, and removal of this test certificate while receiver playback remains visible. The UI sender uses a test-only ephemeral certificate and removes its own record afterward. Readiness is awaited within a bounded polling loop; rendering assertions are retained. Together with the earlier thirteen integration passes, fourteen distinct TV tests passed. This is simulator evidence only and does not clear the Bonjour failure or physical gate.

The initial SwiftUI-alert focus assertion failed even after action reordering. The native UIAlertController presenter now uses preferredAction=Decline; the final test observes actual focused element/bounds, rather than assuming role or declaration order determines focus. Independent source review of the presenter found no actionable stale-action or transition defects. All temporary signing/Info experiments were removed, and task-owned fixture/discovery processes stopped.


## Discovery diagnosis and reviewer preparation, 2026-10-19

Started from clean `d9160e8`; initial process inspection found no active OpenScreen or xcodebuild process. SSD had 217 GiB free. No application source changes were made in this follow-up.

Launching the existing TV simulator app normally (without a test port) reproduced a ready TCP listener and a started Bonjour advertiser. Host mDNSResponder then recorded `DNSServiceRegister` for OpenScreenTV followed by local-network policy **pending** for `org.openscreen.receiver` and a local-network alert request for `_openscreen2._tcp`. The log excerpt is timestamped 11:55:34 in host-local time. An interactive host DNS-SD browse started at 11:56:18 and ran for more than sixty seconds without a service row. This narrows the immediate registration blocker to an unresolved permission decision; it does not establish denial, a TLS defect or a general tvOS simulator limitation. The earlier piped browse was buffered and is not counted as negative evidence. Computer-use inspection of the simulator timed out, so the requested OS alert's visible location remains unverified. No network security/permission settings were changed or reset.

Sanitized local investigation record: `artifacts/discovery-20261019-observations.txt`. Read-only device discovery still reported the known physical Apple TV unavailable. No new physical installation or approval result is claimed. Independent source review found no service-type/Info.plist mismatch or listener lifetime defect, so no speculative transport workaround was introduced.

Fresh signed tvOS 26.5 simulator suite: **14 passed, 0 failed, 1 skipped**, confirmed by `xcresulttool get test-results summary`. Result: `artifacts/discovery-20261019-tv.xcresult`; build/test log: `artifacts/discovery-20261019-tv.log`. Thirteen playback/receiver integration tests and the deterministic approval/Multiview UI test passed. `testApproveExternalSimulatorSender` explicitly skipped because no coordinated external sender was requested for that run. The UI test passed in 45.864 seconds using the existing DEBUG localhost port, real mutual TLS, explicit remote approval and owned fixture playback. This is not Bonjour or hardware evidence. No fresh iOS regression run is claimed.

Reproduction from the repository, with the loopback fixture server running:

```sh
xcodebuild test -project OpenScreen.xcodeproj -scheme OpenScreenTV \
  -destination 'platform=tvOS Simulator,id=YOUR_TV_SIMULATOR_UUID' \
  -derivedDataPath DerivedDataApproval \
  -resultBundlePath artifacts/YOUR_UNIQUE_RESULT_NAME.xcresult \
  CODE_SIGNING_ALLOWED=YES CODE_SIGN_IDENTITY=- -parallel-testing-enabled NO
```

The reviewer guide is `docs/REVIEWER.md`. Its sample endpoints were checked against the loopback fixture server: all intended pages/MP4/HLS routes returned 200 with expected media types, expired media returned 403, and broken media returned the deliberate invalid nine-byte body. Independent review corrected actual UI labels and manual Pause cleanup. DEMO.md no longer calls the localhost UI route Bonjour coverage. `/embedded` is explicitly limited to localhost port 8765, and the four live URLs are described as sharing one synthetic 320×180 source. No hosted sample origin or submission was created. The task-owned fixture server and Bonjour browser were stopped after checks.

Remaining gates: diagnose the host's pending registration without assuming a permission-reset fix; retest actual advertisement and production sender discovery; reconnect the physical TV for current-protocol installation/approval qualification; then use a physical iPhone/iPad specifically for Local Network permission behavior, Bonjour, remembered reconnect and background/foreground checks. TV-process queue restoration is not established by a sender reconnect test. Issue 15 stays open.


### Current-launch and platform follow-up (no new build)

With internal free space about 11 GiB, reused the installed app rather than building. A fresh normal launch returned PID 59202. At host-local 12:03:17, that exact PID reached listener ready, began Bonjour registration on port 51996, and host mDNSResponder recorded policy `pending` plus an alert request. The current simulator display was inspected: OpenScreen showed its discovery-unavailable message, with no permission dialog. This is current-launch evidence, not a replay of the earlier log. `SO_NECP_LISTENUUID` also reported ENOENT before listener readiness; this alone is not established as the publication cause.

The installed Info.plist contains `_openscreen2._tcp`, the legacy service, and NSLocalNetworkUsageDescription. Its signature is ad hoc and its executable has a UUID. No multicast-entitlement requirement or service declaration defect was found for this specific Bonjour registration.

[Apple TN3179](https://developer.apple.com/documentation/technotes/tn3179-understanding-local-network-privacy) states that tvOS does not support Local Network privacy and that simulator testing does not support that privacy behavior. macOS has its own privacy enforcement and tracks responsible code using code identity; Apple cautions about ad-hoc identity reliability. These facts explain why a tvOS permission prompt is not the appropriate expected recovery. A host/simulator attribution problem remains a hypothesis, not a confirmed code-signing fix. No re-signing, permission reset, setting changes or new credentials were attempted.

The known physical TV remains paired with Developer Mode enabled, but its tunnel is unavailable and the last recorded connection is 2026-10-18 06:41 UTC. A bounded `devicectl device info lockState` request returned CoreDevice error 1011: unable to locate the requested device. The exact CoreDevice hostname did not resolve during a bounded DNS-SD lookup. Host AirPlay browsing returned other services, establishing that host discovery is not universally silent; this does not prove reachability of the paired TV. No unrelated device was contacted or controlled.

The next minimal hardware action is to have the owner wake the known TV and confirm that it is present on the Mac's local network, then retry the read-only device status. There is no evidence supporting unpairing/re-pairing, resetting privacy or granting an unidentified app permission. No actionable permission control has been found, so the earlier proposed permission-approval gate must not be treated as a concrete fix.

Low-storage independent verification: `python3 -m unittest discover -s Tests/Fixtures -v` passed all four owned-HLS fixture regressions. No new Apple build or iOS result is claimed.


## Release-resource closeout, 2026-10-19

Added app-owned privacy manifests: iOS declares UserDefaults reason CA92.1 for app-local BrowserLibrary records, and tvOS declares no app-owned required-reason categories. Both plist files pass plutil validation; XcodeGen resource phases contain both. No final archive privacy-report pass is claimed. Existing Debug GoogleCast.framework declares unlinked device IDs, diagnostics and product interaction for analytics/app functionality; disabling SDK logging alone does not establish a Data Not Collected answer.

Added reproducible app icons using only the existing original Assets/mark.svg: opaque universal 1024 iOS icon, two-layer small/large tvOS icons and standard/wide top shelf resources. Device-platform actool compilation at minimum deployment 18.0 passed for both catalogs with no warnings/errors; output/partial plists are in `.build/icon-check/`. Both target icon settings are present in generated Debug and Release configurations. Native generator: `CLANG_MODULE_CACHE_PATH="$PWD/.build/icon-module-cache" swift scripts/generate-app-icons.swift`. App resources now include original/pairing notices on TV and the Licenses folder on iOS; pinned wrapper/GTMSessionFetcher license texts were copied unmodified. These source/resource checks do not replace final archive inspection.

Generated project Release settings use Swift -O without DEBUG, with signing disabled and empty team at project level. Version/build remain 0.1.0/1. Read-only Keychain inventory, outside the restricted shell, finds one Apple Development identity and no Apple Distribution identity. The restricted shell reported zero and is not the authoritative inventory. No signing credentials/profiles were created or modified.

Independent review of privacy resources, resource phases, icon settings and closeout documents found no actionable inaccuracies. Four fixture regressions and git diff --check pass. No full Apple build was run after these packaging changes. Miradita confirmed cleanup complete and released the shared build slot, but the fresh OpenScreen preflight found only 14 GiB internal / 206 GiB SSD, below the shared 15 GiB internal guard. No archive was started; the slot was released back. No extra deletion was performed. Release archive/export, updated app resource-bundle inspection and physical flows remain unrun.

Draft screenshots reused existing pre-packaging Debug binaries, without a new build. `artifacts/release-screenshots/iphone-browser.png` is 1206×2622, and `ipad-browser.png` is 2064×2752. Both display the owned local fixture; the iPad status bar retains an unrelated app-return breadcrumb and the phone has not started inline playback, so these are review captures, not a final polished store set. Simulator direct SSD screenshot writing returned an OS permission error; the supported stdout path also failed. Temporary files were used for capture and immediately copied to SSD/removed without permission changes. Existing TV UI attachment exports in `artifacts/release-tv-evidence/` are 3840×2160; the four-tile fixture screenshot was visually inspected and shows all four images. These images do not prove physical discovery or HD decoding. The task-owned loopback fixture server was stopped afterward.

The executable closeout checklist is `docs/RELEASE-CHECKLIST.md`, with completed, failing/missing and never-run gates. `docs/STORE-MATERIALS-DRAFT.md` contains unpublished listing, privacy and support drafts plus owner fields. Blockers beyond discovery include Release/signing/archive qualification, final privacy labels/export/age answers, exposed Cast/AirPlay hardware tests, final screenshot selection, product identity/contact/URL decisions, reviewer fixture delivery and companion distribution.


## Unsigned Release archives, 2026-10-19

After the shared lane was released, a fresh storage guard passed with more than 17 GiB internal and 206 GiB SSD. Regenerated the project from the reviewed spec/pinned package resolution and archived source revision `b1d170b` serially for generic iOS and tvOS using Release, `-disableAutomaticPackageResolution -jobs 2 CODE_SIGNING_ALLOWED=NO`. Both commands exited 0 with **ARCHIVE SUCCEEDED**. SSD DerivedData: `DerivedDataApproval`; outputs: `artifacts/release-20261019/OpenScreen.xcarchive` and `OpenScreenTV.xcarchive`; logs: `ios-archive.log` and `tvos-archive.log` in that directory. Each log has one warning: App Intents metadata extraction skipped because no AppIntents.framework dependency exists. No compile errors or other warnings were reported.

`inspection.json` records executable SHA-256 hashes, arm64 architecture, bundle IDs, version 0.1.0/build 1, minimum OS 18.0, icon metadata, notices and every privacy manifest. iOS includes nine privacy manifests and ten license/notice files, plus GoogleCast.framework. TV includes six privacy manifests and seven license/notice files, with no embedded third-party framework. Both contain Assets.car, their app-owned privacy manifest, original LICENSE and no .xctest bundle. TV small icon and standard/wide top-shelf keys are present. Vendor declarations match the privacy worksheet. This is direct archive inventory, not Xcode's aggregate privacy report or proof of SDK network behavior.

Archives are deliberately unsigned: no provisioning changes, credential creation, export, upload, installation or distribution validation occurred. No new runtime test result is implied. Device networking and discovery remain unresolved. After completion, free space was 17.50 GiB internal / 204.32 GiB SSD; the native build lane was released to the dedicated Miradita qualification thread. Current work did not use the internal XcodeBuildMCP result-bundles directory.


## Corrected privacy archives, source b33c4d1

After the serialized lane handoff and a passing 30 GiB internal storage check, both unsigned Release archives succeeded again with the same generic-device commands, jobs=2 and signing disabled. New outputs are under `artifacts/release-b33c4d1/`; inspection.json records source revision, executable hashes, arm64 architecture, privacy manifests and notices. iOS has nine manifests/ten notices; TV has six/seven. Neither contains test bundles. Manifest comparison proves the only declaration change is the explicit empty app-owned NSPrivacyCollectedDataTypes array; vendor declarations are identical. All 486 files in the previous archive/report hash inventory remain unchanged.

Native build lane released after both jobs completed. Corrected Xcode Organizer PDFs remain pending the App Store Connect workstream's foreground UI handoff; source/plist/archive checks do not yet establish that the report error is resolved. No signing, app export, installation, credential changes or upload occurred.


## Corrected Organizer reports verified

The coordinated GUI lane generated both PDFs from the exact b33c4d1 archives. PDFKit extracted the iOS report's three Cast data categories with unchanged purposes and NO linked/tracking flags; neither report contains the previous missing-key error. TV is a valid one-page blank PDF, consistent with its no-collection manifest inventory. Receipt: `artifacts/release-b33c4d1/privacy-report-verification.json`; extracted text: `privacy-report-text.txt`. Original 486-file archive/report hashes and corrected executable hashes were reverified unchanged. Privacy-report packaging gate is now complete; SDK behavior, owner labels, signing/export and hardware qualification remain separate. No new runtime test pass is claimed.
