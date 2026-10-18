# Verification record

Environment: Xcode 26.5 (17F42), Swift 6.3.2, iOS/tvOS 26.5 simulators, deployment baseline18. Original synthetic H264/AAC fixtures are served by the local fixture script. No private account, hosted relay or proprietary media is used.

## Evidence by boundary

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
| Physical iPhone/AirPlay/TV pair | Not run | No connected physical iPhone; physical Apple TV was left undisturbed |
| Broader TV families | Not implemented/tested | See compatibility matrix and focused issue briefs |
| Hosted CI | Not run | Workflow exists; new repository has no provisioned remote |

## Failures found and corrected

Runtime checks exposed missing generated-project resource copying, a navigation delegate signature mismatch, an unsafe ready-port assumption (`NWListener.port` was zero before ready), rejected embedded srcdoc navigation and two test-harness lifecycle races. Corrections preserve real media, blocking and authentication assertions; no failing case was skipped or replaced with a mock result. Pairing expiry was corrected to stop new admissions while preserving already authenticated playback. Stale channel callbacks are rejected after rotation/reconnection. Audit regressions also corrected failed-navigation/cached-document discovery identity and the tvOS media ATS policy.

Negative wrong-secret tests deliberately produce system TLS decryption-error diagnostics. These are expected rejection evidence; test status, not log keyword counts, determines pass/fail. App diagnostics never print source URLs, packet contents, pairing secrets or raw underlying errors. System AVFoundation/WebKit diagnostics can include framework details outside app logging control; do not publish captures from private sessions.

## Reproduction

1. `xcodegen generate`.
2. `python3 scripts/serve-fixtures.py` and keep it running for integration/UI tests.
3. `swift test --scratch-path .build`.
4. `cargo +1.90.0 test --locked --manifest-path Tools/filters/Cargo.toml` and `python3 Tools/filters/generate.py --check`.
5. Run OpenScreen and OpenScreenTV test schemes with explicit simulator destinations and repository-local derived data. See DEMO.md and CI workflow.

The run used separate iOS and tvOS DerivedData paths. Test result bundles/screenshot attachments remain local and are not source artifacts. Screenshots of pairing codes must not be published.

## Physical acceptance still required

Record phone/TV models, OS, source fixture, build revision and route used. Prove visible output, HLS/progressive compatibility, seek/live behavior, natural queue progression, source expiry, network interruption/reconnect, local-network denial and phone lock/background duration. Test AirPlay separately from native receiver ownership. Check VoiceOver, Dynamic Type, iPad split view, private screenshots/restoration and long sessions before release. A passing simulator suite does not close any physical gate.

## Final run results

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
