# Full parity roadmap

Checkboxes mean implemented and evidenced at the stated gate. Simulator evidence does not close a hardware gate. Open items retain the long-term goal; none implies support today.

## Apple milestone

- [x] Separate SwiftUI iOS/iPadOS and native tvOS source targets; dependency-free shared core.
- [x] Shared candidate validation, exact signed identity, HLS variants, queue failure/end semantics.
- [x] Browser tabs, private data store, sanitized library, desktop and per-site recovery implementation.
- [x] Dynamic/all-frame discovery and maintained filtering implementation.
- [x] Phone AVPlayer/AirPlay route UI and encrypted native receiver implementation.
- [x] Complete and record native simulator integration/UI checks, including navigation recovery, production filtering and TV media failure recovery.
- [ ] Physical iPhone → Apple TV AirPlay, direct TV receiver playback, seek and source failure.
- [ ] Physical queue progression, network loss/reconnection and phone background endurance.
- [ ] Accessibility VoiceOver/Dynamic Type and iPad multitasking qualification.

## Discovery and browser reliability

- [ ] Evaluate/adopt maintained Mozilla/DuckDuckGo browser and protection components before expanding custom browser infrastructure; see issue 12.

- [ ] Broaden authorized fixture corpus: multiple embedding vendors, worker/MSE boundaries, MIME hints, unusual redirects and source expiry.
- [ ] Repeatable player compatibility/blocking measurements across corpus and filters.
- [ ] HLS quality switching with source context, live-window controls and source freshness handling.
- [ ] Persistent private authenticated session option distinct from anonymous disposable sessions, if privacy review supports it.
- [ ] Test privacy beyond app storage: screenshots, restoration, queues, crash reports and multiwindow lifecycle.
- [ ] Download/export and other benchmark features discovered during behavior audit, each assessed separately.

## Receivers

- [ ] Chromecast: official iOS SDK integration, SDK terms/privacy audit, Default Media Receiver, capability and CORS tests, real hardware.
- [ ] Google TV / Cast-enabled Android TV: Cast qualification separate from a native Android receiver.
- [ ] Roku: SceneGraph/BrightScript receiver, ECP discovery/launch/input, installed/missing channel, pairing and hardware qualification.
- [ ] Android TV: maintained Media3 receiver, native session protocol, distribution and decoder matrix.
- [ ] Fire OS: native receiver plus maintained Matter Casting evaluation; never new Fling dependency.
- [ ] Fire TV Vega: separate Vega receiver and Matter compatibility/distribution investigation.
- [ ] Samsung Tizen: model/year/region matrix, AVPlay receiver, supported discovery/launch and distribution path.

## Full playback parity

- [ ] Subtitles: authorized embedded/external WebVTT/SRT conversion, language selection, receiver capabilities and provider/license review. Lower priority.
- [ ] Audio/codec differences, adaptive variant selection and live DVR window tests on each family.
- [ ] Remote authoritative queue reconciliation, multiple-controller conflict/takeover and long-session stress tests.
- [ ] Authenticated/expiring sources: document what each receiver can fetch without exporting account credentials.
- [ ] Relay decision only after demonstrated source need; privacy, public API feasibility, costs and self-hosted deployment assessed first.

## Open-source release

- [ ] Naming/trademark and original icon clearance; replace working name as needed.
- [ ] SDK/transitive-license and App Store distribution review for actual shipping configuration.
- [ ] Reproducible release builds, signing instructions, privacy manifest/store disclosures, security contact and receiver distribution.
- [ ] Public repository/issue tracker and CI evidence after a remote is provisioned.
- [ ] No monetization now; optional IAP remains a future decision.

The receiver implementation now includes a single TV-owned queue. The broader reconciliation item concerns multi-controller/revision semantics, not a missing basic queue. Focused local issue briefs are under `docs/issues/`; they have not been filed in an external tracker.
