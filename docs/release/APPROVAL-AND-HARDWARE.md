# Concrete release decisions and minimal hardware pass

## Account and listing decisions

Use the [current release checklist](../RELEASING.md) for the scoped December 15 API results. The previous Developer portal search covered only the old namespace. Do not use that search to infer whether either current identifier is available.

Andrew needs to confirm the owning team, both identifiers, the separate companion record strategy, final names, seller and signing scope. Proposed SKUs are `openscreen-ios` and `openscreen-tvos`, subject to availability. Check for existing registrations and records before proposing new ones. Keep credential changes, uploads and submissions separate.

The [support](https://biermancollective.com/support) and [privacy](https://biermancollective.com/privacy-policy) destinations both returned HTTP 200 on December 15. Confirm the pages cover the two apps and the contacts are monitored. The app-specific [support](support.md) and [privacy](privacy.md) texts remain drafts.

## Smallest useful iPad check: 15 minutes, one sender + one TV

Why hardware is needed: verify real iOS Local Network permission, Bonjour discovery and background recovery. Simulator results cannot answer those questions. An iPad running iPadOS 18+ is sufficient; no purchase or second phone is needed for this first pass.

Before starting: obtain stability clearance, reserve one lane, wake the known Apple TV, connect it and the iPad to the same trusted LAN as the fixture Mac, and verify existing signing/install eligibility. Use ordinary existing installation mechanisms; do not enroll a device, change Developer Mode, reset trust or grant unexpected permissions silently. Use only owned fixtures from the portable package. No CUA/XCTest or new build until the stability pause is lifted.

1. Open the receiver, then OpenScreen on iPad. Start the fixture server with `--lan`; use the Mac's LAN address. Trigger Nearby TVs and handle the expected Local Network permission as the device owner. Record whether TV appears within 30 seconds. If absent, stop and retain status/logs; no network/privacy resets.
2. Select TV, Decline once with the remote: iPad must remain unapproved and playback stopped. Retry and Allow. Play the eight-second owned MP4; confirm moving video/audio and Pause/Play.
3. Disconnect/reconnect: remembered trust must work without a new approval. Background iPad for 15 seconds, return, and check controls/status without duplicate playback.
4. Forget the TV, reconnect, and confirm approval is required again. Exit Multiview if used, pause TV playback and stop fixture server. Record model/OS, build/source, each result and any error; avoid private URLs or pairing secrets.

A pass unlocks a separate short HLS/four-tile/queue and receiver-remote check. Two-controller selective revocation, physical Cast/AirPlay, accessibility and final screenshots still require their own evidence; this first pass does not imply those passed. Stop immediately on crash/resource pressure and preserve data.
