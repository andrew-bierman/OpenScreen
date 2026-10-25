# Cloud qualification and native handoff — 2026-10-25

Verified source: `https://github.com/andrew-bierman/OpenScreen`, branch `feat/native-casting-browser`, clean starting commit `b56eaa5cf01beb3e90e1ed170158cf13a9877355`. Clone used existing Git access. Mini's uncommitted release documents and 27-file bundle are not included in this source handoff. No Mini build/access, public policy edit, store mutation, push or deployment was performed.

No repository or ancestor AGENTS.md or applicable .agents skill was present. No compound-engineering review skill was available. Local review covered the production JS/Swift message boundary, navigation reconciliation, test isolation, and existing pairing/playback test inventory. PR inspection alone was denied: `gh pr list --state all --limit 20 --json number,title,headRefName,state` returned `POST https://api.github.com/graphql: Forbidden`. That operation was stopped without a credential or access workaround; PR state is unknown.

## Reproduced defect and local fix

Discovery capped media candidates at 160 but emitted blob/MSE warnings on every scan and encrypted warnings on every event. A fixture with 500 blob nodes and 50 mutation/encrypted cycles produced 25,550 bridge messages. Each is delivered to the main-actor BrowserTab and updates its limitation state. The JS now emits each of its two fixed limitation messages once per document. Explicit reconciliation rescans replay the bounded known warnings, since BrowserTab clears UI state on navigation commit. This also restores encrypted warnings without requiring a second encrypted event. Valid media detection and the existing candidate budget remain intact.

## Actual Linux results

Toolchain: Node v24.19.0; Python 3.12.14. No Swift or Xcode executable is installed.

- `node --test Tests/Discovery/*.test.mjs`: **11 passed, 0 failed**. Executes production Discovery.js in Node's VM with minimal browser API doubles. Covers relative/signed identities, duplicate detection, dynamic scans, unsupported schemes, candidate/limitation bounds, MIME/timing hints, parent rescan filtering, warning restoration and a playable source after failures.
- The identical final JS suite against pristine b56eaa5: **8 passed, 3 failed**. Failures demonstrate warning flooding (25,550 versus 2 and 202 versus 2) and missing encrypted-warning replay (1 versus 2).
- `python3 -m unittest discover -s Tests/Fixtures -v`: **9 passed, 0 failed**. Four existing HLS continuity tests plus five actual loopback HTTP contracts for expired/broken then valid media, redirect, range/HEAD/416 probes, cookie-dependent rejection and signed-query/missing-path responses.
- Python plistlib parsed both Info.plists and both PrivacyInfo.xcprivacy files successfully. Syntax validation is not privacy-label or archive validation.
- CI source adds the discovery suite on Ubuntu/Node 22; existing fixtures job discovers the new HTTP tests. Hosted CI and Node 22 were not run here.

These tests do not execute WebKit, content blocking, TLS/Keychain pairing, AVPlayer decoding or receiver playback. The HTTP recovery test proves fixture responses, not player recovery. No filter regeneration or Apple archive verification is claimed.

## Exact Apple regression handoff

Use the existing authorized Apple lane after its owner clears scheduling. Do not share Mini coordinator 01a14172-7eba-701d-8917-d1f36451c014 concurrently for builds. Apply/review this local commit in that lane and use its existing tools/signing. Record the resulting source SHA and device/simulator destinations.

```sh
python3 scripts/generate-project.py
# Separate terminal, simulator fixtures only:
python3 scripts/serve-fixtures.py
swift test --scratch-path .build
xcodebuild -project OpenScreen.xcodeproj -scheme OpenScreen -destination "platform=iOS Simulator,id=$IOS_SIMULATOR_ID" -derivedDataPath DerivedData -resultBundlePath artifacts/cloud-followup-iOS.xcresult -parallel-testing-enabled NO CODE_SIGNING_ALLOWED=YES CODE_SIGN_IDENTITY=- test
xcodebuild -project OpenScreen.xcodeproj -scheme OpenScreenTV -destination "platform=tvOS Simulator,id=$TV_SIMULATOR_ID" -derivedDataPath DerivedDataTV -resultBundlePath artifacts/cloud-followup-TV.xcresult -parallel-testing-enabled NO CODE_SIGNING_ALLOWED=YES CODE_SIGN_IDENTITY=- test
```

Set the two simulator IDs to actual available devices and use unused result paths. The OpenScreen scheme includes BrowserIntegrationTests (browser, playback and Apple transport tests) and BrowserUITests; OpenScreenTV includes TVIntegrationTests and TVUITests. Retain the existing real tests, especially:

- ApprovalPairingTests: first approval, remembered reconnect, Decline/stale/cancel, replacement wire ID, expiry, revocation, trust-capacity and wrong certificate pin.
- NativeReceiverModelTests: browsing preserves session; remembered reconnect does not autoplay.
- PlaybackTests: expired/broken failures retain queue; natural end advances exactly once.
- ReceiverHostTests: broken/expired source removal recovers playback; retry preserves identity; stale end cannot skip.

Add a real-WebKit check for repeated blob mutations/encrypted events and native reconciliation warning restoration. The Node suite cannot close that integration gate. Keep sender malformed-response and injected Keychain-write-failure gaps from AUDIT.md open.

## Physical native route acceptance

Follow REVIEWER.md with owned fixtures. Production pairing is **TV Allow/Decline**, not a code flow; the earlier scratch handoff's code-pairing assumptions are superseded by this verified source.

1. With existing installation eligibility and owner-authorized permissions, open receiver and phone/tablet on the same trusted LAN. Run the existing fixture server on the Mac with `--lan`; use its LAN IP, not localhost. Discover through Nearby TVs; Decline once, then retry and Allow. Record discovery time and permission outcome.
2. Browse `/`, `/dynamic`, `/hls` and `/production-protection`. Keep protection enabled; confirm intended media discovery, popup/ad suppression and visible native TV playback with sound. Use the native receiver destination, not the local/AirPlay option. Verify pause/play/seek and queue transitions. `/embedded` is simulator-only due to its localhost URL.
3. Exercise `/expired.mp4` and `/broken.mp4`, then retry/remove and cast valid media. Interrupt connectivity and restore it; confirm useful error, reconnect and no duplicate playback. Background/foreground the phone, relaunch it and verify remembered trust without autoplay. Forget and confirm renewed TV approval.
4. With two approved controllers, revoke one while real queue/Multiview playback runs: only that controller loses authorization while the other continues controlling. Keep this separate from legacy PSK tests.
5. Capture final owned-media screenshots and record model/OS, source/build, exact fixture, visible/audio result, recovery outcome and evidence paths. Four 320×180 streams do not qualify HD/4K capacity. Do not publish signed URLs, personal names or trust data.

## Release gates and current policy direction

Use shared **Bierman Collective** company policy/support/contact; do not implement the app-specific routes proposed in older release drafts. The checked-in source identifies the general policy as `https://biermancollective.com/privacy-policy`, support as `admin@biermancollective.com` and privacy contact as `privacy@biermancollective.com`. These are source-backed references, not fresh live/contact verification. Obtain the approved shared support URL from the company source before final metadata; do not invent it. No public policy or store state was edited.

Still open: current V2 physical phone-to-TV acceptance, real WebKit validation of this JS fix, final screenshots, Mini release-bundle/hash reconciliation, Apple identifiers/signing/store setup, approved privacy labels/metadata, reviewer sample delivery and submission authorization. Historical Apple builds remain historical evidence, not qualification of this new local change.

## Follow-up review of 1c7c198

A fresh source review traced Discovery.js into BrowserTab's didCommit, didFinish, provisional-navigation failure and reconcileDiscoveryDocument paths. No additional production-code defect was established in the warning-flood change; production JS remains exactly as in 1c7c198. This was a separate review pass by the implementing agent, not an independent-agent or Apple-runtime sign-off.

- **Missed media / legitimate updates:** warning state is separate from candidate identity/budget. New URLs, including refreshed signed URLs on the same media element, still emit after warnings and repeated play/metadata/duration events. Same-URL title/type/height updates remain deduplicated by the pre-existing candidate behavior; this patch neither adds nor claims to fix metadata refresh.
- **Scope/reset:** each injected document/frame owns its own closure. Messages keep the injected navigation scope; BrowserTab rejects stale scopes. didCommit clears displayed state, so a deliberate rescan must replay known warnings even when no new encrypted event occurs. New documents start with empty warning state; cached documents can replay their existing state. Node tests model the Swift scope/reset boundary; actual WebKit callback ordering remains unqualified.
- **Memory:** warning Set has at most two fixed strings; it does not retain blob URLs or event objects. The existing media Set retains at most 160 normalized URLs and clears on rescan. Multiple frames each have their own bound; there is no new global page-memory guarantee.
- **Event bounds:** ordinary scans/encrypted events emit at most two warnings per document. An explicit rescan can add at most two warning messages plus the existing 160 candidates. Repeated explicit rescans or hostile direct bridge calls are outside this ordinary-event flood fix; do not claim an absolute lifetime IPC cap. Both warning types are informational (not per-element state), so repeated identical warnings need not refresh the single native limitation label.

Five additional regression tests cover native reset/replay, navigation scopes, frame isolation, changed media sources and independent warning/candidate budgets. Final results: **16 discovery tests pass; nine fixture tests pass**. Running the identical final discovery suite against b56eaa5 produces **10 passes and six failures**. The expanded suite replaces the earlier 11-test totals for the final handoff. No Apple or physical gate has been closed.
