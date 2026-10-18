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
| Hosted CI | Not run | Workflow exists; new repository has no provisioned remote |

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

The longer physical run exposed a real fixture error: the sliding HLS playlist changed discontinuity identity for overlapping media and retained only six seconds against its nine-second minimum. The repaired fixture has a two-second target, twelve-second window, stable discontinuity numbering, and absolute segment identities. Four deterministic regressions failed before the correction and pass afterward across 100 reload sequences. See RFC8216 §6.2.2 and `Tests/Fixtures/test_live_playlist.py`; CI now runs them.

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
