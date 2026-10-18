# OpenScreen

A native, open-source iPhone/iPad browser for finding authorized web video and playing it on a TV. **OpenScreen is an uncleared working name.** This is an early implementation, not verified iWebTV parity or an App Store release.

The app uses SwiftUI, WebKit and AVPlayer. It includes tabs, ephemeral private browsing, sanitized bookmarks/history, desktop mode, dynamic media discovery, maintained content filters with per-site recovery, local playback/AirPlay and a separate native tvOS receiver with encrypted pairing and Multiview. No backend, analytics, monetization, credential forwarding or phone relay is included.

See [compatibility and evidence](docs/COMPATIBILITY.md), [verification](docs/VERIFICATION.md), [checkbox roadmap](docs/ROADMAP.md) and [architecture](docs/ARCHITECTURE.md) and [audit](docs/AUDIT.md). The full multi-TV goal remains open; unimplemented families are not shown as working destinations.

## Build

Requires macOS, Xcode 26.5 or a compatible later SDK, Swift 6, and XcodeGen. iOS/tvOS deployment target is 18.0. The checked-in `project.yml` generates the project; generated Xcode project/user state is ignored.

```sh
python3 scripts/generate-project.py
open OpenScreen.xcodeproj
swift test --scratch-path .build
```

Select `OpenScreen` for iPhone/iPad or `OpenScreenTV` for Apple TV. Simulator builds use no signing. For devices, choose your own team and enable signing in a local Xcode build configuration; no team ID or provisioning profile is committed. Bundle identifiers use the neutral `org.openscreen` namespace and must be changed if unavailable for distribution.

For XcodeBuildMCP users, pass project, scheme, simulator ID and a repository-local `--derived-data-path` explicitly. Do not inherit another project's defaults. See [demo workflow](docs/DEMO.md).

## Use

Enter a website address, play its video if necessary, then open **Detected videos**. Select a source to choose local/AirPlay, Google Cast or a native OpenScreen TV receiver. Sources are observations, not a promise that a TV can authenticate or decode them. `blob:`, MSE internals, DRM and paywalls are not bypassed.

For system AirPlay, select the route in Now Playing. For the native receiver, open OpenScreenTV on the TV, choose it on the phone and enter the displayed short-lived pairing secret. Pairing is memory-only. Explicitly play the selected source after connection; a reconnection reads TV status before playback. Keep the receiver open and both devices on a trusted network. Never share the pairing secret.

For Google Cast, use the official Cast button to connect, then explicitly play a selected source. SDK mini and expanded controls remain available while browsing. Private sources are currently blocked for this integration because SDK session restoration/storage cannot yet be reliably cleared and qualified. Physical Cast playback is still unverified.

Site controls can reload with protection off and restore it. Filter conversion cannot implement every upstream rule; a blocked player is a compatibility bug worth reporting. The native TV route can add selected sources to a four-tile Multiview grid with one audio selection; the phone stays connected while browsing another source. The native path has passed simulator-to-physical-Apple-TV playback, queue/reconnect and four visible 320×180 live-fixture checks. HD/4K decoder capacity and physical-phone background endurance remain unverified. Clear browser history/bookmarks in the library. Private tabs do not persist history or website storage, and private queues remain in memory. Private mode does not hide traffic from websites, network operators or your TV.

## Fixtures and tests

```sh
python3 scripts/serve-fixtures.py
# In another terminal:
swift test --scratch-path .build
# Run the OpenScreen scheme's tests on an iOS simulator in Xcode.
```

The integration suite requires the local fixture server at `127.0.0.1:8765`. It exercises actual WebKit and AVPlayer, including owned HLS/MP4 media, redirects, blocking recovery, wrong pairing secrets and broken/expired media. No borrowed media or account credentials are needed. Physical AirPlay/TV behavior, background endurance and receiver-family parity require the separate hardware checklist.

Original code, vector mark and synthetic fixtures are MIT licensed. Bundled filtering data and converter dependencies have separate licenses and notices; see [THIRD_PARTY_NOTICES.md](THIRD_PARTY_NOTICES.md). MIT does not relicense those components.
