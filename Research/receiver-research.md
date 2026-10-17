**Research value: high** — Official documentation supports native Swift senders and exposes important receiver, proxy, and discontinued-SDK constraints.

# Receiver and parity assessment

Researched 2026-10-17. This is documentation evidence, not hands-on iWebTV or receiver validation. No production integration was inspected in this research task. “M” means official marketing/documentation confirms a claim; “U” means behavior unverified. Implementation and tests must be tracked separately by subsequent milestones.

## Prior art and competitor signals

[iWebTV’s homepage](https://iwebtv.app/) markets tabs, bookmarks, search/history/privacy, filtering/pop-up blocking, subtitles, queues, live streams and up-to-4K direct stream casting. Its [FAQ](https://iwebtv.app/faqs) distinguishes persistent authenticated private sessions from disposable anonymous sessions. It describes quality variants, desktop mode, queue duplicate suppression, spammy-video suppression, per-site ad blocking and browser-data clearing. Display-ad blocking excludes video ads. It explicitly identifies direct, phone-relayed and subscription-cloud-relayed playback; Chromecast/Samsung compatibility can require either relay, and cloud incompatibility can fall back to the phone. These are meaningful parity requirements, not proof that every source works.

| Capability | iWebTV evidence | OpenScreen implemented | Tested |
|---|---|---|---|
| Tabs/bookmarks/history/search | M homepage; U behavior | Not assessed | No |
| Private + disposable sessions, desktop mode | M FAQ; U behavior | Not assessed | No |
| Ads/trackers/pop-ups; per-site recovery | M homepage/FAQ; U efficacy | Not assessed | No |
| Discovery/quality variants/duplicate and spam suppression | M FAQ; U reliability | Not assessed | No |
| Playback controls/queue progression/live | M homepage; U detailed controls | Not assessed | No |
| Automatic multilingual subtitles | M homepage; U formats/provider | Not assessed | No |
| Discovery and connection recovery | M FAQ troubleshooting; U reconnect semantics | Not assessed | No |
| Phone/cloud relay and direct-path indication | M FAQ; U endurance/security | Not assessed | No |

The [supported-device guide](https://iwebtv.app/recommended-tv-devices.html), updated July 2026, rates Roku and native Android TV receivers highly. It explicitly separates legacy Fire OS from Vega OS: its companion is unsupported on Vega. Samsung/no-install statements there conflict with FAQ instructions about a Samsung player app; retain that uncertainty rather than promising universal compatibility.

## Receiver plan

All families below are iWebTV documentation-confirmed; all actual behaviors and all OpenScreen hardware tests remain U. Integration status is a research proposal, not implemented support.

| Family | Proposed supported path | Constraints and validation gate |
|---|---|---|
| Apple TV | SwiftUI/tvOS AVPlayer receiver with app-owned authenticated LAN control; optional system AirPlay picker | Receiver must be open for app-owned discovery. Validate real iPhone/Apple TV, source codecs, local-network denial, background phone and reconnect. AirPlay is a separate system path, not evidence the custom receiver works. |
| Chromecast | Official native iOS Cast SDK + Default Media Receiver initially | Default receiver needs no custom hosting/registration; custom receiver needs app ID/registration and hosted receiver. CORS, codecs and source authentication remain gates. |
| Android TV / Google TV | Cast when device supports it; later dedicated Media3 receiver | Cast-enabled and native receiver are distinct paths. Device decoder support varies. Native app requires Play distribution and its own control/discovery integration. |
| Roku | BrightScript/SceneGraph receiver; ECP discovery/launch/input | ECP is public, not a universal media receiver. Receiver app/store publication and mobile-control settings matter. Validate installed/absent app and already-running launch/input. |
| Fire OS | Native receiver + Matter Casting evaluation | Fling support ended March 5, 2026; reject it for new work. Validate Matter availability per model/OS, commissioning, app identity and attestation. |
| Fire TV Vega | Separate Vega content receiver + Matter Casting | Not an Android APK target. iOS Matter client can remain shared; receiver uses Vega cluster APIs. Distinct hardware and distribution gate; beyond current iWebTV compatibility. |
| Samsung Tizen | TV web receiver using AVPlay; evaluate supported discovery/launch protocol separately | Model/year/region and distribution gates. AVPlay supports remote media, HLS/DASH, cookies and user agent properties, but source/session compatibility requires hardware tests. Do not assume one generic TV protocol. |

[Apple’s AVRoutePickerView](https://developer.apple.com/documentation/avkit/avroutepickerview) provides public system AirPlay selection. [AVPlayer](https://developer.apple.com/documentation/avfoundation/avplayer) is the native playback foundation. App-owned tvOS control is an architectural inference, not an Apple-provided casting protocol.

[Google iOS integration](https://developers.google.com/cast/docs/ios_sender/integrate) supplies sessions, discovery and media controls; [registration](https://developers.google.com/cast/docs/registration) distinguishes the default receiver from custom receivers. [Custom receiver documentation](https://developers.google.com/cast/docs/web_receiver/basic) explains CORS; [supported media](https://developers.google.com/cast/docs/media) requires device-specific codec capability checks. URLs playable on iOS may fail on Cast. [SDK terms](https://developers.google.com/cast/docs/terms) are proprietary terms, distinct from the repository license; require official controls/Cast button, user-initiated casting, privacy-safe logs and policy compliance. Resolve the registration guide/terms wording and content-responsibility clauses before release; do not label Google’s SDK open source.

[Roku ECP](https://developer.roku.com/dev/docs/external-control-api) exposes HTTP input and app deep links; [roInput](https://developer.roku.com/dev/docs/roinput) documents receiver handling and the supports_input_launch manifest flag. These support a purpose-built receiver, not arbitrary installed-channel control.

[Amazon’s discontinuation notice](https://developer.amazon.com/docs/fling/integrating-amazon-fling-into-your-android-app.html) recommends Matter Casting. [Vega integration](https://developer.amazon.com/docs/vega/0.24/vega-matter-casting-integration) documents iOS discovery/commissioning and separate Fire OS/Vega receiver APIs, content launching, media state and app identity. The [Project CHIP Darwin bridge](https://github.com/project-chip/connectedhomeip/blob/master/examples/tv-casting-app/darwin/MatterTvCastingBridge/MatterTvCastingBridge/MCCastingApp.h) is Apache-2.0 source; pin/review the full dependency and attestation/distribution requirements before adoption.

[Media3](https://github.com/androidx/media) is the reputable native Android playback candidate. Its [format support](https://developer.android.com/media/media3/exoplayer/supported-formats) separates containers from underlying device decoders; [device guidance](https://developer.android.com/media/media3/exoplayer/supported-devices) recommends physical testing. Audit notices and transitive codecs at integration time.

[Samsung AVPlay](https://developer.samsung.com/smarttv/develop/guides/multimedia/media-playback/using-avplay.html) supplies adaptive playback beyond HTML video. Its [API](https://developer.samsung.com/smarttv/develop/api-references/samsung-product-api-references/avplay-api.html) exposes COOKIE/USER_AGENT properties; [adaptive streaming](https://developer.samsung.com/smarttv/develop/guides/multimedia/adaptive-streaming.html) documents bitrate constraints. Samsung SDK/store terms remain a release audit item.

## Implementation decisions and evidence gates

Choose SwiftUI iOS/tvOS; JavaScript/React Native would not eliminate receiver work. First prove public, unauthenticated HLS/progressive discovery → authenticated paired tvOS control → TV-owned playback. Keep capability types honest about formats, live seekability, headers and session lifetime. Test redirects, expiry, cookies, source failure, reconnect, queue continuation and phone suspension using authorized fixtures. Never send browser cookies indiscriminately or log signed URLs.

Avoid a relay in the first milestone. Document unsupported sources explicitly. A relay adds bandwidth/hosting costs and exposes session/media data; phone suspension prevents assuming indefinite local service. Establish source-specific need and public-API feasibility before adopting one. A successful simulator playback or mock transport does not satisfy any physical receiver gate.
