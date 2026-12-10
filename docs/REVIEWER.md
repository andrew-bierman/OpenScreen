# Reviewer setup and reproducible checks

The [external reviewer path](#external-reviewer-walkthrough) is pending as of 2026-12-10. The [developer setup](#prerequisites-and-setup) uses a local fixture server. Native Apple TV playback requires OpenScreenTV and approval using the TV remote.

## External reviewer walkthrough

**2026-12-10 · External access pending.** The intended audience is an external store reviewer using an eligible iPhone or iPad and an Apple TV on the same local network. Use the matched OpenScreen sender (`org.openscreen.browser`) and OpenScreenTV receiver (`org.openscreen.receiver`). The [candidate record](RELEASE-CHECKLIST.md#platform-candidate-evidence) lists the proposed 0.1.0 (1) pair at `8a9aa5c`. The reviewer coordinator must confirm both actual build identities before handing over access instructions.

| Input | Prerequisite and owner action |
| --- | --- |
| Owned MP4 and HLS | Andrew approves an externally reachable HTTPS origin for the owned [eight-second MP4](../Fixtures/media/sample.mp4) and [HLS master](../Fixtures/media/master.m3u8). The reviewer coordinator needs publication of the MP4, the [nested playlist](../Fixtures/media/vod.m3u8) and its segments with working relative paths, and supplies both exact playable URLs to the reviewer. [Fixture provenance](../Fixtures/README.md) |
| Companion installation | Andrew approves the distribution method and reviewer access for the matched Apple TV build. The reviewer coordinator needs the approved install link or exact instructions and any required reviewer eligibility or invitation, then confirms that the intended audience can install and open that build alongside the matched sender. |

1. Install the matched sender and companion using the approved access instructions. Open OpenScreenTV and leave it on the Ready to connect screen. Open OpenScreen on the iPhone or iPad and allow its Local Network prompt when requested.
2. Open the approved sample page containing the MP4. In OpenScreen use **Media**, **Play**, then **OpenScreen TV receiver**. Select the TV under **Nearby TVs**. The sender shows **Waiting for TV approval**. Choose **Allow** with the TV remote.
3. On the sender choose **Play selected source (replace TV queue)** and confirm moving video and audio on the TV. Repeat with the HLS sample on the matched pair. Use the approved sample pages or play links supplied with the review notes.
4. The reviewer coordinator records the date, reviewer access context, device/OS and both build identities, the receiver installation and launch result, the MP4 and HLS playback results including nested playlist and segment access, and the on-TV approval result. Link the resulting receipts from the [readiness index](READINESS.md).

## Prerequisites and setup

- Mac with Xcode 26.5 (the locally verified toolchain), Swift 6 and XcodeGen.
- For physical qualification, iPhone/iPad and Apple TV running iOS/tvOS 18 or later, with local development signing already configured.
- Phone/tablet, TV and fixture-hosting Mac on the same trusted local network; receiver app open. Local Network access must be permitted by the device owner. Do not weaken network security to make a test pass.
- Keep DerivedData, package caches and result bundles on the external SSD; check free space first. Do not commit signing profiles, team IDs, private keys or personal screenshots.

From the repository on the SSD:

```sh
python3 scripts/generate-project.py
python3 scripts/serve-fixtures.py --lan
```

Run the OpenScreen scheme on the phone/tablet and OpenScreenTV on Apple TV, with explicit SSD DerivedData and local signing overrides. The server uses HTTP port 8765 and must remain running. Use the Mac's LAN IP address below; loopback on a physical device refers to that device, not the Mac. Do not expose this fixture service to the internet.

For simulator-only browsing/playback, omit `--lan` and use `http://127.0.0.1:8765`. Simulator Keychain tests require `CODE_SIGNING_ALLOWED=YES CODE_SIGN_IDENTITY=-`. These are ad-hoc simulator signing settings, not physical-device signing instructions. See [DEMO.md](DEMO.md) for test commands.

## Authorized sample content

All committed footage is generated from FFmpeg testsrc2 with a synthesized sine tone and is offered under the repository MIT license. No borrowed footage/music, login or streaming subscription is required. See [fixture provenance](../Fixtures/README.md).

Replace `MAC_LAN_IP` with the fixture Mac's local address:

| URL | Purpose |
| --- | --- |
| `http://MAC_LAN_IP:8765/` | Browser page with progressive MP4 |
| `http://MAC_LAN_IP:8765/dynamic` | Video inserted after a short delay |
| `http://MAC_LAN_IP:8765/hls` | HLS playback |
| `http://MAC_LAN_IP:8765/live` | Sliding synthetic live HLS |
| `http://MAC_LAN_IP:8765/multiview` | Four distinct live URLs for Multiview |
| `http://MAC_LAN_IP:8765/media/sample.mp4` | Direct eight-second MP4 |
| `http://MAC_LAN_IP:8765/expired.mp4` | Expected HTTP 403 failure |
| `http://MAC_LAN_IP:8765/broken.mp4` | Expected invalid-media failure |

The four live URLs share the same 320×180 source content and loop finite segments with discontinuities. They do not establish HD/4K capacity or production live compatibility. `/embedded` currently hardcodes localhost port 8765: use it only with the default-port simulator fixture, not physical-device qualification or a custom server port.

## Native Apple TV walkthrough

1. Open OpenScreenTV. Expect Ready to connect without an empty player or persistent loading indicator. A discovery error or Try again is not evidence that the TV is discoverable.
2. Browse the fixture home page on the phone. Open Media: N to show Detected Media, select Play, then OpenScreen TV receiver.
3. Select the receiver under Nearby TVs. Expect Waiting for TV approval. Media must not start just from selecting the TV.
4. Confirm Decline has initial TV focus, then deliberately select Allow with the remote. Expect connected receiver status on the phone.
5. Select Play selected source (replace TV queue). Confirm moving video/audio, then Pause, Play and Seek.
6. Add another source to the TV queue and check Next queued source. The MP4 is eight seconds long; pause while inspecting state.
7. Pause, disconnect and reconnect. Expect the same paused item and queue without another approval or autoplay. Record app relaunch separately: restarting the TV app is not the same as reconnecting a sender, and queue persistence across TV-process termination is not established.
8. Open `/multiview`. Play the first detected live source, then Continue browsing and add the remaining sources with Add selected source to Multiview.
9. Confirm four visible moving tiles. Check Listen, Fullscreen, Return to grid, Retry stream and Remove stream. Exit Multiview and inspect the queue player.
10. Use Forget this TV on the phone or Paired phones on TV; reconnect and require fresh approval.
11. Repeat first connection with Decline, and separately allow a request to expire. Controls must remain unavailable until approval.
12. Exit Multiview, pause playback, then stop the fixture server when finished. The manual receiver UI exposes Pause; the automated hardware test sends Stop.

For selective revocation, approve two separately identified senders, start playback and revoke one on TV. That sender must lose control while the other sender and TV-owned playback continue. Record the actual result; this remains a qualification gate.

## Automated hardware path

`NativeReceiverHardwareTests/testPhysicalTVPlaybackQueueAndFourLiveViews` is opt-in. Set in the test-runner environment:

```text
OPENSCREEN_RUN_HARDWARE_TESTS=1
OPENSCREEN_FIXTURE_BASE_URL=http://MAC_LAN_IP:8765
```

Optional `OPENSCREEN_TV_SERVICE_NAME` must identify exactly one discovered receiver. The test removes sender trust for that TV and requires someone to select Allow on the TV. It checks playback, queue progression, status-first reconnect and four live views, then attempts acknowledged stop cleanup. Without explicit opt-in it skips; a skip is not qualification. Running this from an iOS simulator against physical TV does not prove physical iOS networking.

## Evidence and release limitations

Record revision, model/OS, simulator versus hardware for each endpoint, fixture, actual discovery result, approval, visible/audio playback, queue/reconnect outcome and result-bundle path. Capture only owned-fixture playback without personal device names.

The deterministic TV UI test uses a DEBUG localhost port and real mutual TLS plus explicit approval. Its passing result qualifies that isolated transport/UI/playback path, not Bonjour. Historical physical tests used the earlier secret-based protocol and do not qualify the current approval flow.

On 2026-10-19, the host Bonjour daemon recorded the running TV simulator's registration with local-network policy `pending` and an alert request. A host browse found no V2 advertisement. A fresh launch reproduced this on the macOS host, but no actionable prompt was visible. Apple TN3179 states that tvOS does not implement Local Network privacy and simulator testing does not qualify that behavior. Do not interpret this host-side symptom as a request to enable a tvOS permission, or as evidence of denial/TLS failure. No network permissions/settings were changed. Physical Apple TV remained paired but unavailable to Xcode; a live status request returned CoreDevice error 1011 (device not located). See [issue 15](issues/15-local-tv-approval-qualification.md) and [exact verification evidence](VERIFICATION.md).

A physical iPad/iPhone is needed specifically for first-launch Local Network behavior, production Bonjour selection, Allow/Decline, remembered reconnect after phone relaunch, and background/foreground behavior against an available physical TV. Simulator success cannot satisfy these checks. Four small streams do not qualify HD/4K decoding, long-duration playback or accessibility with a physical Siri Remote/VoiceOver.

Session-dependent media, browser-local blob/MSE and DRM are not guaranteed exportable. Browser credentials are not forwarded to TV. No DRM or paywall bypass is provided. Google Cast and other receiver families have separate qualification gates in [COMPATIBILITY.md](COMPATIBILITY.md).
