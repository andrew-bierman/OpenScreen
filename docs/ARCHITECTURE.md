# Architecture decisions

## Reuse before custom implementation

Prefer maintained open-source components and official platform SDKs before adding browser, blocking, media-format or receiver-protocol code. A dependency should replace work and bring tested behavior. Evaluate its actual exported API, release activity, iOS public-API compatibility, license/transitive obligations and privacy/network defaults. Keep integration code small; document a concrete reason when custom logic remains necessary. The current custom browser/discovery and Apple receiver code is replaceable implementation, not a commitment to owning every subsystem.

Brave adblock-rust plus upstream lists is already the adopted blocking implementation. Before expanding custom browser lifecycle/protection code, evaluate Mozilla BrowserKit WebEngine and DuckDuckGo's packaged protection scripts against the existing fixtures. DuckDuckGo elementHiding and its pinned maintained settings are now bundled through the upstream Apple bundler, with no app services or runtime config fetch. Full browser applications are also source-reuse candidates, but must not be described as drop-in SDKs without a successful integration. See the [library assessment](../Research/library-reuse.md) and [bounded adoption task](issues/12-library-adoption.md).

## Native Apple stack

SwiftUI owns navigation, forms, sheets and system typography. WKWebView bridges are required for detailed WebKit controls on the iOS 18 baseline; AVRoutePickerView supplies Apple's supported AirPlay picker. React Native would still need the same WebKit restrictions, casting SDKs and receiver apps, without a demonstrated advantage for this scope. [Google documents a native iOS SDK](https://developers.google.com/cast/docs/ios_sender); no React Native wrapper is required.

`CastCore` contains validated media candidates, HLS variant parsing, explicit receiver capability data, URL redaction, queue transitions and receiver commands. `Apps/iOS/Browser` owns each tab's website data store, navigation scope and candidate set. `Apps/iOS/Playback` owns the phone's AVPlayer queue. `Apps/SharedReceiver`, the iOS receiver UI and tvOS host own the separately paired native route. No framework is linked merely to hide platform differences.

## Discovery is a bounded observation

Document-start scripts run in every frame, observe video/source changes and media events, and gather URL hints from page APIs. They also search shadow roots, where many web-component players keep their `<video>`: those made with `attachShadow`, open or closed, and open ones written in the HTML. Native code validates shape, size, scheme and navigation scope. Exact signed URLs are retained in memory for identity; the address bar and tab list show what the page has (`webView.url`), while saved addresses (bookmarks and history) omit fragments, credentials and query strings, except an allowlist of plain-token content keys on named hosts and paths (YouTube `v` on `/watch`, `list` on `/watch` and `/playlist`, `list` on youtu.be; see `SavedAddressPolicy`). HLS quality parsing does not itself prove the media or child segments can play.

WebKit does not offer unrestricted public interception of arbitrary HTTP(S) requests through WKURLSchemeHandler. Cross-origin frames, workers, opaque responses, MSE and protected players can hide URLs. The app reports those limits instead of using private APIs or decrypting content. See [browser research](../Research/browser-research.md).

## Protection and recovery

Brave adblock-rust runs at build time to convert maintained EasyList/EasyPrivacy data to native WebKit rule JSON. Unsupported rules are reported in the manifest. The app compiles the bundled data with WKContentRuleListStore before navigation and displays compilation failure. Per-tab, per-site exceptions remove filtering before a reload; restoring protection reloads with the list again. This is not full uBlock/scriptlet parity. Blocking effectiveness and authorized-player compatibility are tested together.

## Source and session privacy

Candidates and queues are not Codable persistence models. Browser history/bookmarks store sanitized navigation metadata; private tabs use nonpersistent website data stores and suppress automatic history. The app does not indiscriminately export cookies, headers or signed URLs to discovered TVs. Explicit playback sends only a selected source to a paired receiver. Logs must never include source URLs, packet bodies or pairing secrets. Background private UI is obscured; OS/network/device privacy is outside the meaning of an ephemeral browser session.

## Two Apple playback paths

Phone AVPlayer plus system AirPlay is separate from TV-owned playback. The production native receiver advertises a versioned Bonjour service and uses Network.framework mutual-certificate TLS. Each app has a persistent P-256 identity in non-synchronizing ThisDeviceOnly Keychain storage. Apple Swift Certificates signs the local X.509 certificate using its SecKey wrapper; Swift ASN.1 performs DER serialization. Public SecIdentityCreate supplies the TLS identity without exporting private key bytes. The prior TLS-PSK initializer and explicit legacy host path remain regression helpers, outside the normal product flow.

On first selection the TV displays Allow/Decline. Before a valid hello and saved trust or local approval, the command gate rejects media control and withholds playback metadata. Trust records bind the actual TLS peer certificate SHA-256 fingerprint, not a claimed name or packet ID; at most eight peers are remembered. The phone saves the TV pin after acceptance and refuses a known selected identity mismatch. Revoking a phone removes its pin and closes matching authenticated channels while TV-owned playback continues. Keychain errors fail closed.

This is trust on first use on a trusted LAN. Names, Bonjour TXT and self-signed certificates do not independently identify the physical device, and name-only approval does not defeat an active attacker during first use. Remembered pins protect later connections from certificate substitution. No account backend, certificate authority service or manual secret transcription is introduced. See the [pairing plan](plans/2026-10-18-local-tv-approval.md) and [library assessment](../Research/pairing-library-assessment.md).

Native control uses bounded length-prefixed JSON inside TLS. Only selected HTTP(S) media URLs with no URL credentials are accepted. A paired sender may select LAN media servers; unpaired clients cannot use the receiver as a fetch endpoint. Playback status derives from AVPlayer, not merely command acknowledgement. Source errors retain the item; disconnects do not start it again. Optional external WebVTT/SRT subtitle URLs travel with the selected item; the phone (local playback) and the TV (native receiver) each fetch them directly from the subtitle host over an ephemeral session, with no browser cookies, and convert them locally with `CastCore`. The phone sender wraps commands in session metadata (session ID, expected revision, operation ID) and serialises them; commands issued before the first session reply are held and flushed after it. A TV status lists up to 25 queue items around the current one, with short titles and an ID for each, and the subtitle labels of the current item. A phone that does not own the session sees no private title or label. A packet holds 16,384 bytes, so a status that is too large sends shorter titles first, then fewer queue items, then no subtitle labels. The queue list also tells the phone that this TV accepts the commands that play or remove an item and choose subtitles; an older TV would close the connection on them. See [protocol implementation](../Apps/SharedReceiver/) and its integration tests.

## Receiver expansion and relays

Use Google's official Cast SDK and a documented receiver path for Cast-enabled devices. Roku needs its own channel, Fire OS/Android TV need receiver-specific work, Fire TV Vega differs from Android, and Samsung needs model-specific validation. Amazon Fling has ended standard support. See the [receiver research](../Research/receiver-research.md).

No relay is committed. A source bound to phone cookies, expiring URLs or a different codec needs source-specific evaluation. A phone cannot promise indefinite background proxy uptime; a server adds bandwidth costs, data exposure and deployment operations. Before adding one, record the exact need, public-API feasibility, privacy model, cost scenarios and self-hosting choices. Never interpret URL extraction as permission to bypass DRM, paywalls or authentication.

## Native Multiview

The native TV route owns up to four AVPlayers and reports optional capability/tile fields over its authenticated channel. The existing queue player enters the grid without reloading. Other tiles are separate from the queue; exactly one supplies audio. Streams are independent and not synchronized. Queue progression pauses during Multiview and reconciles an ended primary item on exit. Removing the queue-backed tile stops it but retains the queue for explicit Retry/Next after exit.

The sender model belongs to the window root, so source sheets can close while the user browses another tab. It tracks private source provenance independently of presentation. Closing the private browser session or backgrounding cancels and clears private sender state; explicitly cast TV playback continues until stopped. Forgetting a phone revokes its control connection and does not stop TV-owned playback. This follows direct receiver ownership rather than secretly stopping the TV when a phone sheet closes.

Apple's AVMultiviewManager is unavailable on tvOS; this implementation reuses AVPlayer and a small AVPlayerLayer rendering bridge with SwiftUI layout and native buttons. Four is an implementation ceiling, not a verified aggregate decoder budget. Physical model/codec tests remain mandatory. Standard Cast receivers support one media element; multiview on other families requires its own receiver solution. No cloud mosaic or transcoding service is introduced.


## Official Google Cast sender

The pinned official GoogleCastDynamic product owns discovery, pairing, sessions, receiver queue and native device/mini/expanded controls. The application delegate configures it once with discovery diagnostics and logger output disabled, first-tap discovery and background suspension. The source sheet builds media only on an explicit command; reconnect/resume reads receiver status without reloading any selected source. Request identities and current-client identities reject stale callbacks.

Only non-private HLS/progressive candidates enter this adapter. Exact signed source URLs are required for receiver fetches; browser cookies, page URLs, page titles and custom data are not forwarded. A fixed generic media title limits metadata export. The receiver still receives the selected media URL. No claim is made that this SDK disables all Google service telemetry. Private sources remain rejected pending storage/restoration qualification.

The 4.8.6 binary module map lacks a self-link directive. The app and directly importing test target explicitly link the same SPM-provided GoogleCast framework; no binary is vendored or package source patched. Swift 6 delegate conformances use @preconcurrency because these Objective-C SDK protocols lack isolation annotations and require main-thread use.
