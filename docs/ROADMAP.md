# Full parity roadmap

Checkboxes mean implemented and evidenced at the stated gate. Simulator evidence does not close a hardware gate. Open items retain the long-term goal; none implies support today.

## Launch order · December 15, 2026

The browser and receiver ship from the same source tree. The [release checklist](RELEASING.md) tracks the proposed 1.0.0 (1) pair. The October hardware results below cover the previous pairing flow.

1. **Validate the candidate** (opsc-64q0). Coordinated playback, discovery bounds and tvOS registration landed in [#1](https://github.com/andrew-bierman/OpenScreen/pull/1), [#2](https://github.com/andrew-bierman/OpenScreen/pull/2) and [#3](https://github.com/andrew-bierman/OpenScreen/pull/3). Repeat both native suites after the identity change in [#5](https://github.com/andrew-bierman/OpenScreen/pull/5). Preserve the result bundles.
2. **Confirm store access in parallel** (opsc-2zuh). Verify both current identifiers, record ownership, permitted signing and reviewer access. Finalize disclosures and screenshots after qualification.
3. **Prove approval on hardware** (opsc-p8oy). Record discovery, Decline, Allow, playback, relaunch, Forget and recovery with a physical sender and TV.
4. **Qualify the advertised routes** (opsc-mxev). Check AirPlay, Cast, queue, Multiview, selective revocation and accessibility. Remove unsupported claims before review.
5. **Validate signed builds and hand off to TestFlight** (opsc-2oai). Match the two archives to the tested commit, verify privacy reports and obtain approval before upload.

## Apple milestone

- [x] Separate SwiftUI iOS/iPadOS and native tvOS source targets; dependency-free shared core.
- [x] Shared candidate validation, exact signed identity, HLS variants, queue failure/end semantics.
- [x] Browser tabs, private data store, sanitized library, desktop and per-site recovery implementation.
- [x] Dynamic/all-frame discovery and maintained filtering implementation.
- [x] Phone AVPlayer/AirPlay route UI and encrypted native receiver implementation.
- [x] Replace manual secret entry with nearby-TV selection, explicit TV approval and Keychain-backed certificate trust; remove the idle empty player.
- [ ] Resolve/qualify cross-app TV Bonjour publication; a bound listener is insufficient. iOS-hosted discovery passes, tvOS simulator publication currently does not ([issue 15](issues/15-local-tv-approval-qualification.md)).
- [ ] Qualify the changed approval protocol on physical Apple TV: fresh Allow/Decline, remembered relaunch, individual revocation and playback continuity. Earlier PSK hardware evidence does not close this gate.
- [x] Complete and record native simulator integration/UI checks, including navigation recovery, production filtering and TV media failure recovery.
- [ ] Physical iPhone → Apple TV AirPlay, direct TV receiver playback, seek and source failure.
- [ ] Physical queue progression, network loss/reconnection and phone background endurance.
- [ ] Accessibility VoiceOver/Dynamic Type and iPad multitasking qualification.

## Discovery and browser reliability

- [x] Evaluate Mozilla/DuckDuckGo components; adopt pinned DuckDuckGo elementHiding and maintained configuration with actual-WebKit player/recovery tests. Mozilla wholesale embedding has a documented package-boundary blocker; see [12-library-adoption.md](issues/12-library-adoption.md).

- [ ] Broaden authorized fixture corpus: multiple embedding vendors, worker/MSE boundaries, MIME hints, unusual redirects and source expiry.
- [ ] Repeatable player compatibility/blocking measurements across corpus and filters.
- [ ] HLS quality switching with source context, live-window controls and source freshness handling. The phone player has all three: after a failure it reports a signed link's declared expiry, reopens the source's page and puts the renewed link in the same queue position. Open: freshness handling for Cast and the native TV receiver, and hardware qualification.
- [ ] Persistent private authenticated session option distinct from anonymous disposable sessions, if privacy review supports it.
- [ ] Test privacy beyond app storage: screenshots, restoration, queues, crash reports and multiwindow lifecycle.
- [ ] Download/export and other benchmark features discovered during behavior audit, each assessed separately.

## Receivers

- [x] Chromecast: official iOS SDK sender, Default Media Receiver, native SDK picker/mini/expanded controls, explicit load and queue commands.
- [ ] Chromecast qualification: connected callbacks, queue insertion after single-item load, live/seek/CORS/auth/codecs, suspend/resume/reconnect and physical devices.
- [ ] Private Google Cast: blocked until SDK restoration/storage can be qualified and reliably cleared; native receiver and local playback remain available.
- [ ] Google TV / Cast-enabled Android TV: Cast qualification separate from a native Android receiver.
- [ ] Roku: SceneGraph/BrightScript receiver, ECP discovery/launch/input, installed/missing channel, pairing and hardware qualification.
- [ ] Android TV: maintained Media3 receiver, native session protocol, distribution and decoder matrix.
- [ ] Fire OS: native receiver plus maintained Matter Casting evaluation; never new Fling dependency.
- [ ] Fire TV Vega: separate Vega receiver and Matter compatibility/distribution investigation.
- [ ] Samsung Tizen: model/year/region matrix, AVPlay receiver, supported discovery/launch and distribution path.

## Full playback parity

- [ ] Subtitles: external WebVTT/SRT tracks found by the browser are validated, converted and shown in the phone player (with a track picker) and on the native TV receiver, where the phone chooses the track or turns subtitles off. The TV has its own subtitle picker and previous/next controls in code, with no simulator or hardware evidence yet. Open: embedded tracks, per-family receiver capabilities, hardware qualification and provider/license review. Lower priority.
- [ ] Audio/codec differences, adaptive variant selection and live DVR window tests on each family.
- [x] Phone remote for the native TV: clock, seek, skip, next, stop, subtitle choice, and a numbered queue where any item can be played or removed. An older TV keeps Next, Retry and Remove.
- [ ] Remote authoritative queue reconciliation, multiple-controller conflict/takeover and long-session stress tests. The native phone sender now sends versioned, serialised commands (commands issued before the first session reply are held and flushed after it; a restarted TV or rejected command shows a message), and `NativeReceiverView` exposes a `"Take Over TV Control"` control when `NativeReceiverModel` reports a controller conflict. Open: long-session stress tests and hardware verification ([#54](https://github.com/andrew-bierman/OpenScreen/issues/54)).
- [ ] Authenticated/expiring sources: document what each receiver can fetch without exporting account credentials.
- [ ] Relay decision only after demonstrated source need; privacy, public API feasibility, costs and self-hosted deployment assessed first.

## Open-source release

- [ ] Naming/trademark and original icon clearance; replace working name as needed.
- [ ] SDK/transitive-license and App Store distribution review for actual shipping configuration.
- [ ] Reproducible release builds, signing instructions, privacy manifest/store disclosures, security contact and receiver distribution.
- [x] Public repository, issue tracker, and hosted CI workflows provisioned at [`andrew-bierman/OpenScreen`](https://github.com/andrew-bierman/OpenScreen) (`.github/workflows/ci.yml`, `e2e.yml`, `coordinated-playback.yml`, `release.yml`, `testflight.yml`); see [VERIFICATION.md](VERIFICATION.md).
- [ ] No monetization now; optional IAP remains a future decision.

The receiver implementation now includes a single TV-owned queue. The broader reconciliation item concerns multi-controller/revision semantics, not a missing basic queue. Active implementation, test, CI, and release tasks are tracked in [GitHub Issues](https://github.com/andrew-bierman/OpenScreen/issues), while earlier platform and feature briefs remain under [`docs/issues/`](issues/).

## Multiview and multiple destinations

- [x] Native Apple TV Multiview: up to four independently playing tiles, one audio focus, fullscreen/grid, remove/retry and TV-owned playback.
- [x] Keep the sender connected across browser source selection; clear private sender state independently of sheet dismissal.
- [x] Simulator four-stream progress/failure/audio/queue-exit/expiry/revocation tests.
- [x] Physical Apple TV SD smoke: four visible live images, native remote menu audio/fullscreen/grid, fresh connected status and simulator reconnect preserve queue/position.
- [ ] Physical Apple TV HD/4K decoder/bandwidth/thermal capacity, extended remote navigation and accessibility qualification (local brief [13-multiview-hardware.md](issues/13-multiview-hardware.md)).
- [ ] Receiver-specific multiview: standard Chromecast's single media element is not a multiview implementation.
- [ ] Multiple-TV fan-out and synchronization: separate design and qualification, not implemented (local brief [14-multiple-tv.md](issues/14-multiple-tv.md)).
