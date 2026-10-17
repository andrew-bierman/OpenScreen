# Architecture decisions

## Reuse before custom implementation

Prefer maintained open-source components and official platform SDKs before adding browser, blocking, media-format or receiver-protocol code. A dependency should replace work and bring tested behavior. Evaluate its actual exported API, release activity, iOS public-API compatibility, license/transitive obligations and privacy/network defaults. Keep integration code small; document a concrete reason when custom logic remains necessary. The current custom browser/discovery and Apple receiver code is replaceable implementation, not a commitment to owning every subsystem.

Brave adblock-rust plus upstream lists is already the adopted blocking implementation. Before expanding custom browser lifecycle/protection code, evaluate Mozilla BrowserKit WebEngine and DuckDuckGo's packaged protection scripts against the existing fixtures. Full browser applications are also source-reuse candidates, but must not be described as drop-in SDKs without a successful integration. See the [library assessment](../Research/library-reuse.md) and [bounded adoption task](issues/12-library-adoption.md).

## Native Apple stack

SwiftUI owns navigation, forms, sheets and system typography. WKWebView bridges are required for detailed WebKit controls on the iOS 18 baseline; AVRoutePickerView supplies Apple's supported AirPlay picker. React Native would still need the same WebKit restrictions, casting SDKs and receiver apps, without a demonstrated advantage for this scope. [Google documents a native iOS SDK](https://developers.google.com/cast/docs/ios_sender); no React Native wrapper is required.

`CastCore` contains validated media candidates, HLS variant parsing, explicit receiver capability data, URL redaction, queue transitions and receiver commands. `Apps/iOS/Browser` owns each tab's website data store, navigation scope and candidate set. `Apps/iOS/Playback` owns the phone's AVPlayer queue. `Apps/SharedReceiver`, the iOS receiver UI and tvOS host own the separately paired native route. No framework is linked merely to hide platform differences.

## Discovery is a bounded observation

Document-start scripts run in every frame, observe video/source changes and media events, and gather URL hints from page APIs. Native code validates shape, size, scheme and navigation scope. Exact signed URLs are retained in memory for identity; user-visible addresses omit query strings and credentials. HLS quality parsing does not itself prove the media or child segments can play.

WebKit does not offer unrestricted public interception of arbitrary HTTP(S) requests through WKURLSchemeHandler. Cross-origin frames, workers, opaque responses, MSE and protected players can hide URLs. The app reports those limits instead of using private APIs or decrypting content. See [browser research](../Research/browser-research.md).

## Protection and recovery

Brave adblock-rust runs at build time to convert maintained EasyList/EasyPrivacy data to native WebKit rule JSON. Unsupported rules are reported in the manifest. The app compiles the bundled data with WKContentRuleListStore before navigation and displays compilation failure. Per-tab, per-site exceptions remove filtering before a reload; restoring protection reloads with the list again. This is not full uBlock/scriptlet parity. Blocking effectiveness and authorized-player compatibility are tested together.

## Source and session privacy

Candidates and queues are not Codable persistence models. Browser history/bookmarks store sanitized navigation metadata; private tabs use nonpersistent website data stores and suppress automatic history. The app does not indiscriminately export cookies, headers or signed URLs to discovered TVs. Explicit playback sends only a selected source to a paired receiver. Logs must never include source URLs, packet bodies or pairing secrets. Background private UI is obscured; OS/network/device privacy is outside the meaning of an ephemeral browser session.

## Two Apple playback paths

Phone AVPlayer plus system AirPlay is separate from TV-owned playback. The native tvOS receiver receives commands over Network.framework TLS 1.2 PSK with AES-128-GCM. A cryptographically random 128-bit TV secret bootstraps the identity; Bonjour names alone are untrusted. Codes expire for new admissions, while authenticated playback continues. Explicit rotation/revocation closes channels. Secrets and queues remain memory-only. Persistent pairing would require Keychain storage and a reviewed lifecycle.

Native control uses bounded length-prefixed JSON inside TLS. Only selected HTTP(S) media URLs with no URL credentials are accepted. A paired sender may select LAN media servers; unpaired clients cannot use the receiver as a fetch endpoint. Playback status derives from AVPlayer, not merely command acknowledgement. Source errors retain the item; disconnects do not start it again. See [protocol implementation](../Apps/SharedReceiver/) and its integration tests.

## Receiver expansion and relays

Use Google's official Cast SDK and a documented receiver path for Cast-enabled devices. Roku needs its own channel, Fire OS/Android TV need receiver-specific work, Fire TV Vega differs from Android, and Samsung needs model-specific validation. Amazon Fling has ended standard support. See the [receiver research](../Research/receiver-research.md).

No relay is committed. A source bound to phone cookies, expiring URLs or a different codec needs source-specific evaluation. A phone cannot promise indefinite background proxy uptime; a server adds bandwidth costs, data exposure and deployment operations. Before adding one, record the exact need, public-API feasibility, privacy model, cost scenarios and self-hosting choices. Never interpret URL extraction as permission to bypass DRM, paywalls or authentication.
