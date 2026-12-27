# Contributing to OpenScreen

Detailed build notes, test runbooks, and release/screenshot workflows for contributors.

## Build and signing

Requires macOS, Xcode 26.5 or a compatible later SDK, Swift 6, and XcodeGen. The iOS/tvOS deployment target is 18.0. The checked-in `project.yml` generates the project; generated Xcode project and user state are ignored.

```sh
python3 scripts/generate-project.py
open OpenScreen.xcodeproj
swift test --scratch-path .build
```

Select `OpenScreen` for iPhone/iPad or `OpenScreenTV` for Apple TV. Simulator tests use ad-hoc signing (`CODE_SIGNING_ALLOWED=YES CODE_SIGN_IDENTITY=-`) so `Security.framework` can exercise app Keychain identities. This needs no developer team or provisioning profile; fully unsigned simulator tests cannot qualify persistent pairing. For devices, choose your own team and enable signing in a local Xcode build configuration; no team ID or provisioning profile is committed. The [release handoff](docs/RELEASING.md) lists the current bundle identifiers and remaining account checks.

For XcodeBuildMCP users, pass project, scheme, simulator ID, and a repository-local `--derived-data-path` explicitly. Do not inherit another project's defaults. See [demo workflow](docs/DEMO.md).

## Fixtures and tests

```sh
python3 scripts/serve-fixtures.py
# In another terminal:
swift test --scratch-path .build
# Run the OpenScreen scheme's tests on an iOS simulator in Xcode.
```

The integration suite requires the local fixture server at `127.0.0.1:8765`. It exercises actual WebKit and AVPlayer, including owned HLS/MP4 media, redirects, blocking recovery, certificate approval/rejection, remembered trust, and broken/expired media. Explicit legacy PSK tests retain wrong-secret coverage; the production UI has no code-entry path. No borrowed media or account credentials are needed. Physical AirPlay/TV behavior, background endurance, and receiver-family parity require the separate hardware checklist.

The approval flow without code entry requires its own physical qualification; cross-app Bonjour publication currently fails on the tvOS simulator and is tracked in [issue 15](docs/issues/15-local-tv-approval-qualification.md); earlier results do not qualify the changed pairing protocol.

Pairing uses Apple Swift Certificates, Swift ASN.1, and Swift Crypto with pinned versions and separate Apache-2.0 notices. See the [pairing library assessment](Research/pairing-library-assessment.md) for the Xcode 26 package-linking fix and trust boundary.

Original code, vector mark, and synthetic fixtures are MIT licensed. Bundled filtering data and converter dependencies have separate licenses and notices; see [THIRD_PARTY_NOTICES.md](THIRD_PARTY_NOTICES.md). MIT does not relicense those components.

## End-to-end tests

Run `scripts/e2e` on macOS with Python 3.10+, XcodeGen, Xcode 26.5, and simulator runtimes for iPhone 16 Pro Max, an iPad, a small iPhone and Apple TV 4K (3rd generation, 1080p). `--lane core` runs the iPhone and Apple TV journeys, and `--lane layouts` runs the iPad layouts and checks the address field on a small iPhone. Without a lane, both run. Add `--results DIR` to keep the result bundles in a new directory. CI runs each lane as its own `macos-latest` job on pushes to `main`. Pull requests skip every Mac job, so start all three workflows on your branch before merging: run `gh workflow run <file> --ref <branch>` for `ci.yml`, `e2e.yml` and `coordinated-playback.yml`.

The test harness reserves `127.0.0.1:8765` for the checked-in media server. It generates the pinned project in a temporary copy under Xcode's `DerivedData` directory, uses ad-hoc simulator signing, and removes its builds and disposable devices on exit. Leave the port free. Set `IOS_RUNTIME` or `TVOS_RUNTIME` to a compatible simulator runtime identifier if multiple versions are installed.

- Browse to a dynamic video, open detected media, pick a player, manage the queue, and verify private tabs leave the original discovery intact.
- Check nearby TV pickers without initiating a connection. Verify AVPlayer decoding, seeking, error handling, and queue advancement with local MP4 and HLS media.
- On Apple TV, approve a local TLS sender, verify playback controls, then revoke the phone.

A skipped or missing test fails the run. The separate two-device `scripts/test-coordinated-playback.sh` scenario needs an isolated hosted Mac. Physical network discovery and AirPlay require device checks.

## App Store screenshot drafts

On a Mac with XcodeGen, `uv`, Xcode 26.5, and matching iOS and tvOS simulators, run from a clean SSD checkout:

```sh
nice -n 10 uv run scripts/app_store_screenshots.py
```

The [spec](scripts/screenshots.json) follows [Cirque’s capture and framing layout](https://github.com/andrew-bierman/cirque/tree/db7f973/apps/apple/scripts) and adds an Apple TV target. The command builds ad-hoc Debug apps, creates one disposable simulator at a time, captures the actual app with `simctl`, and removes only the devices it creates. It requires iPhone 17 Pro Max, iPad Pro 13-inch (M5), and Apple TV 4K (3rd generation, 1080p) device types. Set `IOS_RUNTIME` or `TVOS_RUNTIME` to a compatible `simctl` runtime identifier to pin a version.

Raw PNGs stay in ignored `artifacts/app-store/raw`. Review the [framed drafts](docs/app-store/screenshots) at 1320×2868, 2064×2752, and 1920×1080 before committing. Check for system prompts, loading screens, personal information, and clipping. For a slow boot, increase `SETTLE_SECONDS` and retry with `--target iphone-6-9`, `--target ipad-13`, or `--target tvos`. Use `--skip-capture` only to reframe reviewed local captures. Final selection and playback shots require the qualified release candidate.
