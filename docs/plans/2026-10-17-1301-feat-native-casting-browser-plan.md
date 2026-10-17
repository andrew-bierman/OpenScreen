---
title: Native Casting Browser - Plan
type: feat
date: 2026-10-17
artifact_contract: ce-unified-plan/v1
product_contract_source: ce-plan-bootstrap
execution: code
---
# Native Casting Browser - Plan

## Goal Capsule

- Objective: Let people discover and watch authorized web video on their TV without fighting hostile browsing UI.
- Means: Native SwiftUI iPhone/iPad browser and tvOS receiver, with independently testable discovery, protection and playback modules.
- Authority: User brief controls product scope. This repository is separate from Miradita.
- Execution: Implement the first usable Apple milestone, then expand through the full parity roadmap. Hardware validation is a release gate, never inferred from simulator success.
- Stop conditions: Missing toolchain capabilities or unsafe session handling block the affected integration; preserve completed work and document concrete recovery.

---
## Product Contract

### Summary

Build a free open-source casting browser with native Apple controls, maintained blocking technology and clear playable-source information. Deliver an iOS/tvOS implementation with deterministic fixtures and verification, and preserve the broader iWebTV parity goal in a sourced matrix and checkbox roadmap.

### Problem Frame

Web video discovery already works well in the user's benchmark app, but ads, pop-ups and browsing friction make getting to that video unpleasant. A replacement must improve browsing while earning comparable discovery and casting reliability through receiver-specific evidence.

### Requirements

**Browsing and discovery**

- R1. Provide native adaptive SwiftUI browsing with tabs, bookmarks/history, private sessions and desktop-site mode.
- R2. Use maintained ad/tracker filtering, pop-up and unwanted-navigation protection, per-site recovery and clear protection state.
- R3. Discover dynamically inserted and embedded HLS/progressive media with source/quality information and conservative duplicate filtering.
- R4. Show unsupported blob/MSE, DRM, authentication and format limits honestly; never bypass access controls.

**Playback and receivers**

- R5. Establish public authorized iPhone-to-Apple-TV playback using AVPlayer/system AirPlay and a distinct native tvOS receiver integration.
- R6. Support queue management, play/pause/seek, source failures and reconnection without silently claiming a remote session survived.
- R7. Track Apple TV, Chromecast/Google TV, Roku, Fire OS/Vega, Android TV and Samsung separately in the full-parity roadmap, including live, quality and lower-priority subtitles.
- R8. Prefer direct TV-owned playback; explain session-bound sources and phone involvement before adopting any relay infrastructure.

**Privacy and delivery**

- R9. Keep credentials/media URLs ephemeral, validate untrusted page and network inputs, redact diagnostics and exclude private browsing from persistence.
- R10. Provide reproducible fixtures, tests, CI, setup, license notices, screenshots/demo instructions, focused issues and small gitmoji commits.
- R11. Use original flat/vector assets and a neutral working name; defer monetization while preserving future commercial distribution options.

### Key Decisions

- Native Apple UX is preferred over React Native/Expo because receiver integrations still require native protocol work. Governs R1, R5. (session-settled: user-directed — chosen over React Native: native UX and supported casting libraries matter more than sharing UI code.)
- Full parity remains the long-term goal; the first Apple milestone is an evidence gate. Governs R5, R7.

### Acceptance Examples

- AE1. Covers R2, R3: An authorized dynamic video still appears in detected media while fixture advertising/pop-ups are blocked; disabling protection for that site and restoring it are visible actions.
- AE2. Covers R1, R9: Closing a private tab destroys its discovery and website session state without adding history or restored URLs.
- AE3. Covers R5, R6: A failed source produces a readable retry/remove path; disconnecting does not silently drop or advance the queue.
- AE4. Covers R7: Simulator playback is marked simulator-tested and no receiver family is marked hardware-tested without an actual device run.

### Scope Boundaries

DRM circumvention, proprietary assets, paywall bypass and modifications to Miradita are outside the product. Monetization is deferred by request.

#### Deferred to Follow-Up Work

Each receiver-family expansion, subtitles, full authenticated-source compatibility and any justified relay are tracked milestones with acceptance gates, not removed requirements. Do not ship unsupported receiver buttons or present scaffolding as compatibility. A cloud relay is not built until its privacy, bandwidth costs and deployment choices are reviewed.

---
## Planning Contract

### Key Technical Decisions

- KTD1. Use Swift 6 concurrency and SwiftUI with WKWebView/AVKit bridges only where Apple frameworks require them. Target the installed Xcode 26.5 SDK with iOS/tvOS 18 minimum for practical device reach; do not require unavailable Swift 6.4.
- KTD2. Use native WKContentRuleListStore data generated by pinned Brave adblock-rust from EasyList/EasyPrivacy. Keep the converter outside the app, publish list provenance and unsupported-rule counts, preserve MPL/CC BY-SA notices. See Research/browser-research.md.
- KTD3. Install all-frame document-start discovery with DOM/media observations and bounded untrusted messages. Never use private HTTP interception. Keep exact signed URLs for identity; clear candidates on navigation and exclude non-HTTP(S) from casting. See Research/browser-research.md.
- KTD4. Model receiver capabilities and playback state in a small dependency-free Swift package. Use AVPlayer for local/AirPlay playback. Native tvOS control uses Network.framework TLS-PSK with explicit pairing and no backend. A TV-displayed cryptographically random 128-bit secret (32 hexadecimal characters, optionally a local QR) expires after ten minutes; the sender enters/scans it locally and never transmits it as plaintext. The PSK authenticates the selected receiver; Bonjour names are discovery hints, not trusted identities. Keep secrets in memory for this milestone; rotation/revocation disconnects clients and requires pairing again. Bound handshake attempts and input sizes.
- KTD5. Prove public HLS/progressive sources first; session-dependent candidates remain browser-local until an authorized transport is established. Do not transfer all browser cookies or guess that URLs work remotely.
- KTD6. Use system controls, semantic typography and accessibility labels. Maintain independent tab web views and separate nonpersistent private sessions. Bookmarks are explicit user actions; history excludes private tabs.
- KTD7. Use MIT for original code/assets and separate notices for generated filtering data. Google Cast remains an optional future proprietary SDK dependency under its own terms. Reject discontinued Fling for new work. See Research/receiver-research.md.

### High-Level Technical Design

```mermaid
flowchart TB
  UI[SwiftUI browser] --> Tabs[Tab-owned WKWebView]
  Rules[Generated filter lists] --> Tabs
  Tabs --> Discovery[Validated media candidates]
  Discovery --> Queue[Playback queue]
  Queue --> AV[AVPlayer and system AirPlay]
  Queue --> Sender[Paired native receiver client]
  Sender --> TV[tvOS AVPlayer receiver]
```

```mermaid
sequenceDiagram
  participant Person
  participant Browser
  participant Discovery
  participant Player
  Person->>Browser: Open authorized page
  Browser->>Discovery: Navigation-scoped media observations
  Discovery->>Person: Sources and limitations
  Person->>Player: Select source and destination
  Player->>Person: Playback or actionable failure
```

```mermaid
stateDiagram-v2
  [*] --> Idle
  Idle --> Loading: Select source
  Loading --> Playing: Ready
  Loading --> Failed: Source error
  Playing --> Paused: Pause
  Paused --> Playing: Resume
  Playing --> Disconnected: Receiver lost
  Disconnected --> Loading: Explicit reconnect
  Failed --> Loading: Retry or refreshed source
  Playing --> Loading: End and next queued item
```

### Assumptions

- OpenScreen is a temporary name without trademark clearance.
- Physical receivers may not be connected. Build and simulator verification can proceed, while hardware gates remain open.
- No Git remote is provisioned for the new repository. Follow the workflow's local-only route unless one exists at shipping time.
- The first milestone does not prove universal iWebTV discovery reliability; the fixture corpus and hardware acceptance record make remaining gaps inspectable.

### Risks and Dependencies

WebKit does not expose arbitrary HTTP(S) interception, and JS-visible URLs cannot prove receiver codec/authentication compatibility. Declarative blocking has unsupported ABP features and can break players. Pair blocking evidence with playback and offer recovery. Phone background relaying has no indefinite runtime guarantee. See the two Research dossiers for primary sources, SDK terms and receiver-app distribution requirements.

---
## Implementation Units

### U1. Shared models and reproducible project

**Goal:** Establish an independently testable native codebase. **Requirements:** R5, R7, R9, R10. **Dependencies:** none.
**Files:** Package.swift, Sources/CastCore/, Tests/CastCoreTests/, project.yml, Apps/iOS/, Apps/tvOS/.
**Approach:** Implement validated candidates, conservative identity, HLS metadata parsing, receiver capabilities and deterministic queue/session transitions per KTD4. Generate Xcode projects reproducibly with XcodeGen.
**Test scenarios:**
- Signed URLs with different query tokens stay distinct; nonnetwork URLs cannot cast.
- HLS master variants retain resolution and bandwidth; malformed/relative playlist inputs are handled safely.
- Queue deduplicates exact candidates, advances on completion and remains stable on failure/disconnect.
**Verification:** Swift package tests pass and both native targets compile.

### U2. Protected browser and discovery

**Goal:** Make hostile pages comfortable while preserving authorized players. **Requirements:** R1, R2, R3, R4, R9; AE1, AE2. **Dependencies:** U1.
**Files:** Apps/iOS/Browser/, Apps/iOS/Resources/, Tools/filters/, Fixtures/, Tests/BrowserIntegrationTests/.
**Approach:** Implement KTD2, KTD3, KTD6 with native controls, tab-owned state and visible per-site recovery. Test the actual WebKit compiler and injected script rather than only mocks.
**Test scenarios:**
- Delayed video/source updates, nested frames and extensionless media response hints produce scoped candidates.
- Pop-ups are blocked, deliberate links remain usable, protection off/re-enable reloads the site.
- Private history stays empty, closing tabs clears candidates, desktop mode survives reload.
- Fixture blocker rules prevent ad requests while the authorized player remains available.
**Verification:** WebKit integration tests and browser UI smoke run pass; unsupported discovery cases are documented.

### U3. Apple playback and native receiver

**Goal:** Connect discovered public streams to usable playback. **Requirements:** R5, R6, R8, R9; AE3. **Dependencies:** U1, U2.
**Files:** Apps/iOS/Playback/, Apps/tvOS/, Sources/CastCore/Receiver/, Tests/CastCoreTests/ReceiverTests.swift, Tests/AppleIntegrationTests/.
**Approach:** Use AVPlayer and Apple's route picker; implement the KTD4 TLS-PSK native receiver protocol with bounded messages, handshake attempts and source validation. A destination sheet distinguishes system AirPlay from native Bonjour receivers, with searching, empty and local-network failure/permission recovery guidance. Unpaired native receivers open a TV-secret entry form with invalid/expired feedback, retry and cancel; cancellation retains the queue. Show direct/phone involvement clearly. Queue end/failure, retry and reconnect belong to playback state, not view callbacks alone.
**Test scenarios:**
- Public HLS and MP4 prepare; broken/expired streams show failure rather than success.
- Wrong/expired pairing secrets, mismatched receiver identity, malformed messages and exhausted handshake attempts cannot load media; rotation/revocation disconnects clients. Secrets never enter persistence or logs.
- Destination searching/empty/network-failure and invalid/expired pairing states expose recovery; cancel retains the selected source and queue.
- Play/pause/seek and end-of-item update the queue; live duration does not create invalid seek controls.
- Receiver loss preserves queue and exposes reconnect; private URLs are never written to diagnostics.
**Verification:** Both targets compile; available simulator integration tests pass; actual AirPlay and TV-owned playback require separately recorded physical-device runs.

### U4. Audit, roadmap and delivery evidence

**Goal:** Make the delivered scope and remaining parity work reviewable. **Requirements:** R7, R10, R11; AE4. **Dependencies:** U1-U3.
**Files:** README.md, LICENSE, THIRD_PARTY_NOTICES.md, docs/COMPATIBILITY.md, docs/ROADMAP.md, docs/VERIFICATION.md, docs/issues/, .github/workflows/, Assets/, scripts/.
**Approach:** Separate documentation verification, implementation, simulator tests and hardware tests in the parity matrix. Record focused receiver and reliability issues with acceptance gates. Provide fixture, demo and screenshot commands without personal infrastructure.
**Test scenarios:**
- Clean project generation/build and test workflow uses no private paths or credentials.
- Filter generation records pins, list hashes and unsupported counts.
- Matrix references evidence and never converts a simulated result into hardware proof.
**Verification:** CI configuration, docs and asset reproduction are audited; all residual findings remain durable.

---
## Verification Contract

- Shared domain: `swift test` passes from the repository with build output on external storage.
- Apple targets: XcodeBuildMCP simulator build/test commands compile iOS and tvOS from the generated project; record precise destinations and results.
- WebKit: run XCTest integration with deterministic authorized fixtures for dynamic/embedded discovery, protection/recovery and private-session behavior.
- Playback: fixture HLS/progressive, redirect, broken and expired cases; exercise TLS-PSK wrong/expired-secret rejection, rotation/revocation, bounded handshake attempts and no secret persistence. Verify destination discovery/pairing failure recovery and queue retention. Real receiver control/background/reconnect/queue gates remain unchecked until executed.
- UI: capture and inspect simulator screenshots for compact iPhone, iPad and tvOS where available. Dynamic Type and VoiceOver remain explicit device/manual gates when automation cannot prove them.
- Shipping: simplify and independently review the branch diff, persist eligible fixes in focused commits. If no remote exists, keep delivery local and do not invent a PR or CI result.

---
## Definition of Done

Every implemented unit has passing relevant verification and an evidence record. The repository contains no abandoned experimental code, private credentials or personal infrastructure. The first Apple milestone is releasable only after physical-device acceptance; absent hardware is reported as an outstanding gate. Full parity remains incomplete until each roadmap family and feature has its required tests.


## Execution record

- [x] U1: Shared core and generated Apple project compile; four core contracts pass.
- [x] U2: Native browser/discovery/filtering implemented; actual production list compiles and block/off/on recovery preserves video. Cached Back and failed-navigation regressions pass.
- [x] U3: Apple phone player, route UI and encrypted TV receiver implemented. Simulator playback, failure recovery, pairing expiry/rotation and malformed authenticated transport checks pass.
- [x] U4: Independent audit, license inventory, CI configuration, evidence matrix, local issue briefs and reproducible demo workflow delivered.
- [ ] Physical Apple acceptance and release qualification remain open. Sender-model integration, post-ready failure and stalled-peer resource tests remain in issue 11.
- [ ] Full multi-family parity remains open in ROADMAP.md; no non-Apple family is implemented or claimed supported.

Implementation/local verification is complete for these units with the listed exceptions. Release acceptance is incomplete. No remote is configured, so shipping remains local; hosted CI and a PR do not exist. External cross-model review failed with HTTP401; native independent review and fresh validation completed instead. The compounding step adds no separate solution document because the non-obvious lifecycle, resource, filtering and pairing lessons are already captured in tests, architecture, audit and verification records.
