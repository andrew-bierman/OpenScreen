# OpenScreen

A native, open-source iPhone/iPad browser for finding authorized web video and playing it on a TV. **OpenScreen is an uncleared working name.** This is an early implementation, not verified iWebTV parity or an App Store release.

The app uses SwiftUI, WebKit and AVPlayer. It includes tabs, ephemeral private browsing, sanitized bookmarks/history, desktop mode, dynamic media discovery, maintained content filters with per-site recovery, local playback/AirPlay and a separate native tvOS receiver with encrypted pairing and Multiview. No backend, analytics, monetization, credential forwarding or phone relay is included.

See [compatibility and evidence](docs/COMPATIBILITY.md), [verification](docs/VERIFICATION.md), [checkbox roadmap](docs/ROADMAP.md) and [architecture](docs/ARCHITECTURE.md) and [audit](docs/AUDIT.md). The full multi-TV goal remains open; unimplemented families are not shown as working destinations.

Release closeout: [current gates](docs/RELEASE-CHECKLIST.md), [reviewer guide](docs/REVIEWER.md), and [store-material drafts](docs/STORE-MATERIALS-DRAFT.md).

## Build

Requires macOS, Xcode 26.5 or a compatible later SDK, Swift 6, and XcodeGen. iOS/tvOS deployment target is 18.0. The checked-in `project.yml` generates the project; generated Xcode project/user state is ignored.

```sh
python3 scripts/generate-project.py
open OpenScreen.xcodeproj
swift test --scratch-path .build
```

Select `OpenScreen` for iPhone/iPad or `OpenScreenTV` for Apple TV. Simulator tests use ad-hoc signing (`CODE_SIGNING_ALLOWED=YES CODE_SIGN_IDENTITY=-`) so Security.framework can exercise app Keychain identities. This needs no developer team or provisioning profile; fully unsigned simulator tests cannot qualify persistent pairing. For devices, choose your own team and enable signing in a local Xcode build configuration; no team ID or provisioning profile is committed. The [release handoff](docs/RELEASING.md) lists the current bundle identifiers and remaining account checks.

For XcodeBuildMCP users, pass project, scheme, simulator ID and a repository-local `--derived-data-path` explicitly. Do not inherit another project's defaults. See [demo workflow](docs/DEMO.md).

## Use

Enter a website address, play its video if necessary, then open **Media: N**. Select a source to choose local/AirPlay, Google Cast or a native OpenScreen TV receiver. Sources are observations, not a promise that a TV can authenticate or decode them. `blob:`, MSE internals, DRM and paywalls are not bypassed.

For system AirPlay, select the route in Now Playing. For the native receiver, open OpenScreenTV, choose it under **Nearby TVs** on your phone, then select **Allow** on the TV. No code entry is required. Both apps remember certificate identities securely in Keychain; later connections read TV status before playback. Explicitly play the selected source after connecting. Use **Forget** on the phone or **Paired phones** on the TV to remove trust. Keep the receiver open and both devices on a trusted network; first-use approval does not independently verify physical device identity against an active LAN attacker.

For Google Cast, use the official Cast button to connect, then explicitly play a selected source. SDK mini and expanded controls remain available while browsing. Private sources are currently blocked for this integration because SDK session restoration/storage cannot yet be reliably cleared and qualified. Physical Cast playback is still unverified.

Site controls can reload with protection off and restore it. Filter conversion cannot implement every upstream rule; a blocked player is a compatibility bug worth reporting. The native TV route can add selected sources to a four-tile Multiview grid with one audio selection; the phone stays connected while browsing another source. The earlier native transport passed simulator-to-physical-Apple-TV playback, queue/reconnect and four visible 320×180 live-fixture checks. The new approval flow without code entry requires its own physical qualification; cross-app Bonjour publication currently fails on the tvOS simulator and is tracked in [issue 15](docs/issues/15-local-tv-approval-qualification.md); those earlier results do not qualify the changed pairing protocol. HD/4K decoder capacity and physical-phone background endurance remain unverified. Clear browser history/bookmarks in the library. Private tabs do not persist history or website storage, and private queues remain in memory. Private mode does not hide traffic from websites, network operators or your TV.

## Fixtures and tests

```sh
python3 scripts/serve-fixtures.py
# In another terminal:
swift test --scratch-path .build
# Run the OpenScreen scheme's tests on an iOS simulator in Xcode.
```

The integration suite requires the local fixture server at `127.0.0.1:8765`. It exercises actual WebKit and AVPlayer, including owned HLS/MP4 media, redirects, blocking recovery, certificate approval/rejection, remembered trust and broken/expired media. Explicit legacy PSK tests retain wrong-secret coverage; the production UI has no code-entry path. No borrowed media or account credentials are needed. Physical AirPlay/TV behavior, background endurance and receiver-family parity require the separate hardware checklist.

Original code, vector mark and synthetic fixtures are MIT licensed. Bundled filtering data and converter dependencies have separate licenses and notices; see [THIRD_PARTY_NOTICES.md](THIRD_PARTY_NOTICES.md). MIT does not relicense those components.

Pairing uses Apple Swift Certificates, Swift ASN.1 and Swift Crypto with pinned versions and separate Apache-2.0 notices. See the [pairing library assessment](Research/pairing-library-assessment.md) for the Xcode 26 package-linking fix and trust boundary.

## App Store screenshot drafts

On a Mac with XcodeGen, uv, Xcode 26.5 and matching iOS and tvOS simulators, run from a clean SSD checkout.

```sh
nice -n 10 uv run scripts/app_store_screenshots.py
```

The [spec](scripts/screenshots.json) follows [Cirque’s capture and framing layout](https://github.com/andrew-bierman/cirque/tree/db7f973/apps/apple/scripts) and adds an Apple TV target. The command builds ad-hoc Debug apps, creates one disposable simulator at a time, captures the actual app with simctl and removes only the devices it creates. It requires iPhone 17 Pro Max, iPad Pro 13-inch (M5) and Apple TV 4K (3rd generation, 1080p) device types. Set `IOS_RUNTIME` or `TVOS_RUNTIME` to a compatible simctl runtime identifier to pin a version.

Raw PNGs stay in ignored `artifacts/app-store/raw`. Review the [framed drafts](docs/app-store/screenshots) at 1320×2868, 2064×2752 and 1920×1080 before committing. Check for system prompts, loading screens, personal information and clipping. For a slow boot, increase `SETTLE_SECONDS` and retry with `--target iphone-6-9`, `--target ipad-13` or `--target tvos`. Use `--skip-capture` only to reframe reviewed local captures. Final selection and playback shots require the qualified release candidate.

## End-to-end tests

Run `scripts/e2e` on macOS with Python 3.10+, XcodeGen, Xcode 26.5 and
simulator runtimes for iPhone 16 Pro Max and Apple TV 4K (3rd generation,
1080p). On a factory Linux host with the managed Mac bridge, run
`mac-xcode --lock-wait 2400 --dir . -- scripts/e2e`. CI uses this command on
private same-repository PRs to main and on pushes to main.

The test harness reserves 127.0.0.1:8765 for the checked-in media server.
It generates the pinned project in a temporary copy under Xcode's DerivedData
directory, uses ad-hoc simulator signing, and removes its builds and disposable
devices on exit. Leave the port free. Set `IOS_RUNTIME` or `TVOS_RUNTIME` to
a compatible simulator runtime identifier if multiple versions are installed.

- Browse to a dynamic video, open detected media, pick a player, manage the
  queue, and verify private tabs leave the original discovery intact.
- Check Cast and nearby TV pickers without initiating a connection. Verify
  AVPlayer decoding, seeking, error handling and queue advancement with local
  MP4 and HLS media.
- On Apple TV, approve a local TLS sender, play four live streams, switch
  audio, expand and restore the grid, then revoke the phone.

A skipped or missing test fails the run. The separate two-device
`scripts/test-coordinated-playback.sh` scenario needs an isolated hosted Mac.
Physical network discovery, Cast hardware and AirPlay require device checks.
