# Compatibility and parity matrix

Updated 2026-12-19. **Documentation-verified** means an official source describes the benchmark capability. It does not mean its behavior was reproduced. **Implemented** describes code in this repository. **Simulator-tested** and **hardware-tested** require their own evidence in [VERIFICATION.md](VERIFICATION.md). The benchmark app itself has not been exercised during this run.

## Product features

| Capability | iWebTV documentation | OpenScreen implementation | Test status / remaining gap |
|---|---|---|---|
| Tabs, bookmarks, history | Verified homepage/FAQ | Native tabs, sanitized library | Integration/UI evidence recorded separately; history omits query/fragment credentials |
| Search/navigation | Verified homepage | Explicit URL navigation/back/forward/reload | No automatic external search provider or search suggestions yet |
| Private sessions | Verified FAQ private/anonymous modes | Disposable nonpersistent private tabs; no private history/bookmark writes | Persistent authenticated private profile is not implemented |
| Desktop mode | Verified FAQ | WebKit preferred content mode and reload | Actual user-agent/reload simulator test passes; physical browsing qualification open |
| Ad/tracker blocking | Verified homepage; FAQ excludes video ads | Maintained EasyList/EasyPrivacy → Brave → WK rules; DuckDuckGo elementHiding + maintained settings | No general video-ad bypass or complete uBlock rule semantics; manifest records unsupported rules |
| Pop-ups and site recovery | Verified homepage/FAQ | New-window policy and site-specific controls | No universal hostile same-tab navigation classifier; broader compatibility corpus open |
| Dynamic/embedded discovery | Verified product claim; flawless reliability unverified | All-frame DOM/media/resource/API hints, navigation scope and exact deduplication | Workers, MSE/blob, inaccessible internals and DRM are limitations |
| Quality/source details | Verified FAQ | Source method, URL origin, observed dimensions, adaptive HLS label; shared manifest parser | Full adaptive variant selection UI remains open |
| Multiview | User request; benchmark behavior unverified | Native Apple TV grid, up to four streams, one audio focus | Earlier physical SD smoke passed; changed approval-flow qualification, HD/4K capacity and other families remain open |
| Progressive/HLS playback | Verified homepage | AVPlayer direct URL path | Device/session/codec differences remain; source observation is not playback proof |
| DASH and other formats | Detailed benchmark format coverage unverified | DASH labeled; Apple AVPlayer path rejects it | Receiver-specific format support open |
| Play/pause/seek | Benchmark detailed controls behavior unverified | System local player and native receiver controls | Live seek windows and each hardware route need qualification |
| Queues | Verified homepage/FAQ | Ephemeral phone queue and separate TV-authoritative queue | Full multi-controller/revision reconciliation remains open |
| Live streams | Verified homepage | HLS path and finite-duration guard in native receiver | Live DVR/window controls and endurance remain open |
| Subtitles | Verified homepage | Not implemented | Lower-priority full-parity milestone retained |
| Direct TV playback | Verified homepage/FAQ | Native tvOS receiver fetches selected source itself | Earlier native physical SD playback passed; new approval protocol and broader source/device qualification remain open |
| Phone/cloud relay | Verified FAQ | Neither implemented | Needs source-specific feasibility, privacy and cost decision |
| Cookies/headers/expiry | FAQ relay context confirms source-dependent work | No browser credential export; errors retain source/retry | Full authenticated/expiring-source compatibility open |
| Discovery/pairing | Verified supported-device docs | AirPlay system picker; native Bonjour + mutual-certificate TLS, TV approval and remembered Keychain pins | New native approval flow has separate simulator/hardware gates; SDK discovery is not interchangeable |
| Reconnection | FAQ troubleshooting verified; exact behavior unverified | Native status-first reconnection, no automatic restart, ephemeral source/queue | Full session identity/revision/takeover model and hardware background tests open |
| Privacy | Verified FAQ privacy modes | No app analytics/backend, ephemeral sources/queues, redacted display, private storage isolation | Release audit covers crash reports, multiwindow, snapshots and distribution |
| Monetization | Benchmark has paid features; not copied | Free code, no IAP | Optional future IAP is outside current implementation |

## Receiver families

All iWebTV family claims below come from its official [device guide](https://iwebtv.app/recommended-tv-devices.html) and [FAQ](https://iwebtv.app/faqs). All benchmark behavior remains hands-on unverified.

| Family / route | Documented benchmark support | OpenScreen code | Simulator evidence | Physical evidence / requirements |
|---|---|---|---|---|
| Apple TV system AirPlay | Apple TV listed | AVPlayer + public route picker | iOS player tests do not prove AirPlay | Open: iPhone + Apple TV, route selection, seek, queue, lock/background |
| Apple TV native receiver | Apple TV companion path | SwiftUI tvOS AVPlayer + encrypted LAN control | Historical native integration/UI and simulator-to-TV sender pass; new certificate approval qualification pending | Earlier PSK route: physical tvOS26.6 installation, four visible SD live streams, audio/menu/expand/restore and simulator reconnect pass; HD capacity, physical-phone/background endurance open |
| Chromecast | Listed | Official SDK sender, default receiver, controls and queue commands implemented | SDK builder/privacy/disconnected tests and UI route; physical playback pending | Official native iOS Cast SDK under its own terms; Default Media Receiver first, CORS/codecs/auth hardware tests |
| Google TV / Cast-enabled Android TV | Chromecast/native Android paths | Same official Cast sender; native Android receiver pending | Simulator sender evidence only; device qualification pending | Validate Cast certification/receiver availability per device, distinct from native Android app |
| Android TV native receiver | Listed | Not implemented | None | Media3 candidate; receiver app, store distribution, control/discovery, decoder matrix |
| Roku | Listed, highly recommended by benchmark | Not implemented | None | SceneGraph/BrightScript channel, ECP launch/input and mobile-control settings, channel distribution |
| Fire TV Fire OS | Listed | Not implemented | None | Native receiver/Matter Casting evaluation; Fling standard support ended 2026-03-05 |
| Fire TV Vega | Benchmark guide explicitly excludes its companion | Not implemented | None | Separate Vega receiver APIs/distribution; evaluate Matter per model, no Android APK assumption |
| Samsung Tizen | Listed; official pages conflict on companion installation | Not implemented | None | AVPlay web receiver, model/year/region, supported discovery/launch, SDK/store terms and real TVs |

Apple's route picker is a public system API. App-owned tvOS control is this project's protocol, not an Apple-provided casting protocol. Google's SDK can be integrated in Swift; React Native is unnecessary. A Cast-enabled TV is not proof that every native Android TV receiver capability exists.

## Infrastructure, licenses and source limits

The current app needs no hosted service. Custom Google receivers would need registration/app ID and hosted receiver content; the default receiver has a different setup. Every native TV receiver needs its own packaging, distribution and hardware tests. Source cookies, redirects, signed URLs, HLS child resources, CORS and codec availability can each prevent direct playback. A phone-hosted relay cannot promise indefinite background operation. A cloud relay exposes media/session context and creates bandwidth/operations costs; no such decision has been made.

Sources and licensing details: [browser assessment](../Research/browser-research.md), [receiver assessment](../Research/receiver-research.md), [notices](../THIRD_PARTY_NOTICES.md). This matrix is a roadmap and evidence inventory, not a support promise.

Physical Apple TV update (2026-10-17): native receiver installation, authenticated TV-hosted control, four live Playing statuses and four ready layers passed on tvOS26.6. Screenshot presentation remains unresolved; simulator sender pairing and physical-iPhone endurance are still separate gates. See VERIFICATION.md.

2026-10-18 follow-up supersedes the initial capture uncertainty: direct Xcode Devices captures show four visible images, and physical remote-menu plus fresh sustained-status checks pass after fixing the owned live playlist. This qualifies the small fixture path only; see VERIFICATION.md for exact limits.

Current local-TV approval limit: production iOS-hosted Bonjour/TLS tests pass; cross-app tvOS simulator Bonjour publication remains unresolved. The DEBUG localhost UI route qualifies approval/rendering only. Physical V2 qualification is pending. See [local brief 15](issues/15-local-tv-approval-qualification.md) and [GitHub issue #15](https://github.com/andrew-bierman/OpenScreen/issues/15).

Active hosted tracking in [`andrew-bierman/OpenScreen`](https://github.com/andrew-bierman/OpenScreen):
- **CI & release workflows**: `.github/workflows/ci.yml`, `e2e.yml`, `coordinated-playback.yml`, `release.yml`, and `testflight.yml` ([#15](https://github.com/andrew-bierman/OpenScreen/issues/15), [#23](https://github.com/andrew-bierman/OpenScreen/issues/23), [#24](https://github.com/andrew-bierman/OpenScreen/issues/24), [#26](https://github.com/andrew-bierman/OpenScreen/issues/26)).
- **Open feature, discovery, accessibility, and test issues**: [#19](https://github.com/andrew-bierman/OpenScreen/issues/19) (CastCore unit coverage), [#20](https://github.com/andrew-bierman/OpenScreen/issues/20) (BrowserLibrary item deletion), [#21](https://github.com/andrew-bierman/OpenScreen/issues/21) (VoiceOver & Dynamic Type audit), [#22](https://github.com/andrew-bierman/OpenScreen/issues/22) (discovery corpus & edge cases), and [#27](https://github.com/andrew-bierman/OpenScreen/issues/27) (adversarial CastCore/wire tests). Earlier unfiled platform briefs remain under [`docs/issues/`](issues/).
