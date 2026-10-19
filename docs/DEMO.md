# Reproducible demo and screenshots

For reviewer prerequisites, owned sample URLs, acceptance steps and current blockers, see [REVIEWER.md](REVIEWER.md).

1. Generate the project with `python3 scripts/generate-project.py`.
2. Start owned local media: `python3 scripts/serve-fixtures.py`.
3. Run `OpenScreen` on an iPhone simulator with launch arguments `--fixture-url http://127.0.0.1:8765/dynamic` (DEBUG only).
4. Open Detected Media, choose Play, then This device or AirPlay. Inspect playback and queue controls. Device/simulator route availability differs.
5. Run the scheme's UI tests for automatic screenshot attachments of protected browsing, private mode and native playback. Keep `.xcresult` artifacts locally; do not commit private browsing screenshots.
6. Repeat on iPad in portrait/landscape and large Dynamic Type. Use Xcode's accessibility inspector and physical VoiceOver before qualification.

With XcodeBuildMCP, first discover current tools/help. Pass all project/scheme/device arguments and a repository-local DerivedData path explicitly; inherited defaults may belong to another project. Example (replace simulator UUID):

```sh
xcodebuildmcp simulator build-and-run --project-path "$PWD/OpenScreen.xcodeproj" --scheme OpenScreen --simulator-id YOUR_UUID --derived-data-path "$PWD/DerivedData" --launch-args --fixture-url http://127.0.0.1:8765/dynamic
xcodebuildmcp simulator screenshot --simulator-id YOUR_UUID --return-format path
```

The CLI writes screenshot/log artifacts to its configured workspace. Copy only public-fixture screenshots into your chosen ignored `artifacts/` directory. Original vector mark is `Assets/mark.svg`; edit the SVG directly for reproducible flat artwork.

Native TV demo: run `OpenScreenTV` separately. Its idle screen should show Ready to connect, with no empty player or activity indicator. Choose the TV under Nearby TVs on the phone, then use the TV remote to select Allow. The phone must receive accepted status before controls become active; selecting a TV must not start media. Explicitly play the selected source. Disconnect and reconnect to check remembered pairing; use Forget on the phone or Paired phones on the TV for a fresh approval. A physical TV cannot fetch `127.0.0.1` from the Mac: opt into `serve-fixtures.py --lan` on a trusted network and browse the Mac LAN address. Do not expose the fixture service to the internet. Keep personal device names and private-session content out of published demos. Never publish private keys or legacy test pairing secrets.

Hardware evidence needs model/OS, app revision, route used, source fixture, observed output, queue/seek/failure results and phone background duration. Simulator screenshots alone cannot establish that evidence.


## Native Multiview demo

Run the fixture server with `--lan` for physical devices; use the machine's LAN address rather than phone/TV loopback. On simulators, open `http://127.0.0.1:8765/multiview` to discover four distinct owned live URLs backed by the same synthetic 320×180 content. Pair the phone with OpenScreenTV, play the first source, then Continue browsing and add the next detected sources to Multiview using the retained connection. TV controls reopen from the browser's bottom button.

Use Listen to select one audio track, Fullscreen/Return to grid to change layout, and Retry/Remove for individual failures. Exit restores the queue player; a queue-backed tile explicitly removed from Multiview remains available for Retry/Next. Closing a private browser session clears the phone's private connection/status; direct TV playback continues until stopped. Forgetting a phone revokes control while preserving TV-owned playback.

Run the OpenScreenTV scheme's TVUITests for the automated four-live-stream demonstration. Its screenshot attachment is named `Four live Multiview tiles`; it contains no pairing code. The current deterministic test checks the idle screen has no code/spinner, connects through a DEBUG-only localhost port, establishes mutual TLS and drives the TV Allow action before casting. It passed on 2026-10-18 (see VERIFICATION.md); this is not Bonjour coverage. Historical code-reading runs do not qualify the new pairing flow. Simulator decoder success does not establish hardware capacity, sustained live performance or physical Siri Remote accessibility.

Reproduce selected upstream cleanup resources with `python3 Tools/browser-protection/prepare.py --check`. Run the separate official uBO reference with `npm ci --ignore-scripts --prefix Tools/ubo-evaluation` followed by `npm test --prefix Tools/ubo-evaluation`.


### Physical receiver qualification

Use `device build-and-run` with platform tvOS, an explicitly selected device, external DerivedData and local signing overrides. Keep team IDs and profiles out of project.yml. Run the TVUITests target with `testRunnerEnv.OPENSCREEN_FIXTURE_BASE_URL` set to the fixture server's LAN HTTP origin; start the owned fixture server with `--lan`. The default origin remains loopback for simulators.

The opt-in iOS integration test `NativeReceiverHardwareTests/testPhysicalTVPlaybackQueueAndFourLiveViews` requires `OPENSCREEN_RUN_HARDWARE_TESTS=1` and `OPENSCREEN_FIXTURE_BASE_URL` in the test-runner environment. Optional `OPENSCREEN_TV_SERVICE_NAME` must identify exactly one Bonjour result. Use a local-network fixture origin and coordinate the TV remote Allow action while the test waits; no pairing-code environment variable is used by this current flow. Without explicit opt-in the test skips. It controls the TV and attempts acknowledged stop cleanup. Earlier code-based hardware results remain historical evidence of playback, not proof of this changed approval flow.

Playback status and video-layer readiness are separate assertions. Direct Xcode Devices → Take Screenshot captured all four visible images where an earlier XCTest attachment did not. Compare captures and readiness before treating a missing capture image as a display defect. Avoid personal names in approval-screen captures; playback-only captures can document owned fixtures. Native tvOS menus are driven with XCUIRemote Select/Down; their focused child and cell rows differ from ordinary iOS button automation.

While Multiview is active, open a tile’s title menu for Listen, Fullscreen, Retry or Remove. Exit returns to the single player and pairing controls. The UI test requires video surfaces taller than 250 points and fresh connected status with exactly four Playing tiles across sixteen seconds. This is a smoke test, not high-resolution/endurance qualification.

## Signed simulator Keychain tests

The certificate identity and remembered-peer tests require an ad-hoc signed simulator host. Use `CODE_SIGNING_ALLOWED=YES CODE_SIGN_IDENTITY=-`; no paid account, team ID or provisioning profile is needed. With XcodeBuildMCP, append these settings to the explicit test invocation:

```sh
xcodebuildmcp simulator test --project-path "$PWD/OpenScreen.xcodeproj" --scheme OpenScreen --simulator-id YOUR_UUID --derived-data-path "$PWD/DerivedDataApproval" --extra-args CODE_SIGNING_ALLOWED=YES CODE_SIGN_IDENTITY=- -parallel-testing-enabled NO
```

Use the same settings for the OpenScreenTV simulator scheme. A fully unsigned host may return a Keychain entitlement error; that is a harness prerequisite failure, not evidence that remembered pairing works. Test namespaces are isolated from app trust records. The CI workflow uses these signing settings and collects result bundles; hosted CI remains unrun until a remote exists.
