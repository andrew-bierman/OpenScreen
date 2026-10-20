# Concrete release decisions and minimal hardware pass

## Verified direction and existing evidence

Proposed release team: **Bierman Collective LLC**, following Andrew's direction. The account coordinator's existing audit reports authenticated Account Holder + Admin, All Apps/Create Apps, Certificates Identifiers & Profiles, and Cloud Managed Distribution Certificate access. This is supplied account evidence, not a new login or permission grant by this workstream. Read-only verification of the exact identifiers **org.openscreen.browser** (iOS/iPadOS) and **org.openscreen.receiver** (tvOS) is requested from that coordinator; registration/ownership is not yet established.

Website repository: `/Volumes/CrucialX10/andrewbierman/Code/bierman-collective-website`. Its existing app support page uses `admin@biermancollective.com`; config/site.ts uses `privacy@biermancollective.com`. The live general policy is https://biermancollective.com/privacy-policy . Proposed OpenScreen pages, consistent with the existing site route pattern:

- https://biermancollective.com/apps/openscreen/support
- https://biermancollective.com/apps/openscreen/privacy

These two app-specific routes are drafts, not verified live links. Use support/privacy Markdown drafts beside this document to implement them later. Do not substitute another app's policy. Proposed seller/copyright: Bierman Collective LLC / © 2026 Bierman Collective LLC; retain the repository's MIT copyright notices unchanged. Contact monitoring is not independently tested.

## Bundled approval wording — hold until identifier inspection returns

“Approve preparing OpenScreen for distribution under Bierman Collective LLC using org.openscreen.browser for iPhone/iPad and org.openscreen.receiver for Apple TV. Reuse the account's existing authorized cloud-managed distribution signing. If the read-only audit confirms an identifier is absent, register only that exact identifier for its stated platform, with only the capabilities the app actually requires; create only matching provisioning profiles needed for that route. This creates persistent Apple account identifier/profile records. Do not create or rotate certificates, add account roles, grant permissions, or change security settings; stop and report if Apple's workflow requires any of those actions. Prepare/export signed candidate artifacts locally on the SSD. Do not upload or submit.”

This is a draft request, not authorization. Remove any already-satisfied registration/profile action after inspection. If an identifier belongs to another team or is unavailable, do not rename it or register an alternative without an explicit decision. If cloud signing would create/rotate a certificate automatically, stop for a separate exact approval; access to cloud signing does not override that restriction.

Separate publishing decision, once page drafts are reviewed: approve publishing only the two OpenScreen support/privacy routes above on the existing Bierman Collective site, using the existing support and privacy contacts. No website publication is performed now. Final privacy labels, age/export answers, reviewer sample hosting and companion listing strategy remain distinct from signing permission. Current two bundle IDs must not be silently treated as one universal-purchase record.

## Smallest useful iPad check: 15 minutes, one sender + one TV

Why hardware is needed: verify real iOS Local Network permission, Bonjour discovery and background recovery. Simulator results cannot answer those questions. An iPad running iPadOS 18+ is sufficient; no purchase or second phone is needed for this first pass.

Before starting: obtain stability clearance, reserve one lane, wake the known Apple TV, connect it and the iPad to the same trusted LAN as the fixture Mac, and verify existing signing/install eligibility. Use ordinary existing installation mechanisms; do not enroll a device, change Developer Mode, reset trust or grant unexpected permissions silently. Use only owned fixtures from the portable package. No CUA/XCTest or new build until the stability pause is lifted.

1. Open the receiver, then OpenScreen on iPad. Start the fixture server with `--lan`; use the Mac's LAN address. Trigger Nearby TVs and handle the expected Local Network permission as the device owner. Record whether TV appears within 30 seconds. If absent, stop and retain status/logs; no network/privacy resets.
2. Select TV, Decline once with the remote: iPad must remain unapproved and playback stopped. Retry and Allow. Play the eight-second owned MP4; confirm moving video/audio and Pause/Play.
3. Disconnect/reconnect: remembered trust must work without a new approval. Background iPad for 15 seconds, return, and check controls/status without duplicate playback.
4. Forget the TV, reconnect, and confirm approval is required again. Exit Multiview if used, pause TV playback and stop fixture server. Record model/OS, build/source, each result and any error; avoid private URLs or pairing secrets.

A pass unlocks a separate short HLS/four-tile/queue and receiver-remote check. Two-controller selective revocation, physical Cast/AirPlay, accessibility and final screenshots still require their own evidence; this first pass does not imply those passed. Stop immediately on crash/resource pressure and preserve data.
