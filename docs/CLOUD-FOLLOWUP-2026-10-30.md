# Discovery follow-up and coordinated hardware session

2026-10-30 13:44:27 UTC: remote review branch verified at ad914ad78fff83b241e7854e6fc621f4408902ce; base branch remains b56eaa5. Working tree initially clean. No applicable AGENTS.md/.agents skill found. GraphQL access was not retried.

## Reproduced bug and validation

Network hints matched extensions anywhere in a URL, reporting `/track?next=movie.mp4` and `/page#movie.m3u8` as video. Match the parsed pathname instead. The original URL is still emitted without changing its signed query. MIME hints continue to detect extensionless media. Direct DOM media detection is unchanged. This narrows weak timing hints; it does not promise to detect query-routed media without MIME or DOM evidence.

The new regression failed against ad914ad (16 pass, one fail), then the complete discovery suite passed (17 pass, zero fail) with the fix. `git diff --check` passed. Reviewed the two-line production change for URL normalization, preserved MIME fallback and unchanged DOM handling. Linux VM/browser doubles only; WebKit/native/physical gates remain open. No duplicate builds or unrelated tests were run.

## Physical session reservation required

No actual device UDID, receiver instance name, fixture Mac LAN address, signing/install eligibility or reserved session time is available in this cloud checkout. The Mini owner must resolve these existing resources before execution; Mini is currently busy. Do not infer a device identity from the default service name.

- Candidate: install matching sender and receiver from the reviewed follow-up commit; record SHA/build numbers. Native warning/path-hint changes need actual WebKit checking before physical acceptance is claimed.
- Sender: physical iPhone/iPad on iOS/iPadOS 18+, with existing authorized installation eligibility. A simulator sender cannot qualify physical Local Network permissions or background behavior.
- Receiver: awake physical Apple TV on tvOS 18+, running OpenScreenTV in foreground, on the same trusted LAN. Record exact discovered Bonjour instance name; it must match exactly one receiver. A person with the TV remote must be present for Decline/Allow and visible/audio observations.
- Fixture host: existing Mac on that LAN, running `python3 scripts/serve-fixtures.py --lan` on port 8765; provide its actual LAN HTTP origin. No localhost, credentials, URL path, query or fragment. Do not expose it publicly or change network/security settings.
- Reserve one exclusive Apple build/device lane with the Mini coordinator before installing, building or running tests. Do not overlap existing work or alter its release-doc edits.

The existing opt-in selector is `BrowserIntegrationTests/NativeReceiverHardwareTests/testPhysicalTVPlaybackQueueAndFourLiveViews` in the OpenScreen scheme. Configure the test runner with:

```
OPENSCREEN_RUN_HARDWARE_TESTS=1
OPENSCREEN_FIXTURE_BASE_URL=http://<actual-Mac-LAN-IP>:8765
OPENSCREEN_TV_SERVICE_NAME=<exact-unique-Bonjour-instance>
```

This test forgets the selected TV's sender trust, requires fresh TV approval, exercises MP4 progression/queue/status-first reconnect/four live views and attempts acknowledged stop cleanup. Coordinate those effects before starting. It does not replace manual browser discovery/ad-blocking, Decline, physical permission handling, background/foreground/relaunch, visible/audio observation, two-controller selective revocation or final screenshots. The tested fixture streams are 320×180; they do not qualify HD/4K capacity.

Manual first pass: discover receiver through Nearby TVs, Decline then Allow, browse `/production-protection`, `/dynamic` and `/hls`, select native receiver (not AirPlay), confirm moving picture/audio and controls. Check `/broken.mp4` and `/expired.mp4` followed by a supported cast, disconnect/reconnect and phone background/return. Keep sender malformed-response and injected Keychain-write-failure negatives open until exercised in the Apple lane.

Publication is review-only. Hosted CI/draft PR/required-check status remains unknown because the prior GitHub API denial has not been retried. No release, store action, credentials, permission changes or local device operations were performed.
