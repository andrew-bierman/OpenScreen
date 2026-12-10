# Concrete release decisions and minimal hardware pass

## Apple account and signing review

Review recorded 2026-12-10 from the coordinator's 2026-10-20 read-only receipt (`openscreen-apple-readonly-20261020.json`), as transcribed in commit `b56eaa5cf01beb3e90e1ed170158cf13a9877355`. The coordinator inspected the proposed **Bierman Collective LLC** team. The App Store Connect result is from a search for the name `OpenScreen` with All Types and All Statuses selected. It leaves differently named records and records outside the session's visibility unresolved. The Developer portal results are scoped to the inspected team. [Previous readiness notes](../READINESS.md)

| Target and exact bundle ID | Apple Developer portal App ID result | App Store Connect record result |
| --- | --- | --- |
| iOS/iPadOS · `org.openscreen.browser` | Exact identifier returned “No result found” under Bierman Collective LLC. | The name search returned no `OpenScreen` result. Exact bundle ID lookup and reusable record status are pending. |
| tvOS · `org.openscreen.receiver` | Exact identifier returned “No result found” under Bierman Collective LLC. | The name search returned no `OpenScreen` result. Exact bundle ID lookup and reusable record status are pending. |

The same receipt reports Account Holder + Admin, All Apps/Create Apps, Certificates, Identifiers & Profiles access, and Cloud Managed Distribution Certificate access. Existing cloud-managed distribution is a proposed route for both targets. Matching provisioning profiles, capability coverage, and actual signing and export for both IDs still need verification. The project lists both IDs, uses a blank development team, and disables signing by default. [XcodeGen project](../../project.yml)

### Pending account decisions

| Item | Owner and next action |
| --- | --- |
| Exact App Store Connect lookup | The account coordinator needs an authorized read-only session with visibility into the proposed team's app records, or a dated receipt with that scope. Inspect the bundle ID on each visible record for both exact IDs. For each ID, record the team, date, visibility and exact match or scoped absence. For a match, capture the record's Apple ID, name and status for Andrew's reuse decision. |
| Owning team and record strategy | Andrew confirms the owning team and whether to reuse any exact match or approve separate records and any needed App ID registrations after checking both inventories. Bierman Collective LLC and separate records remain proposals. |
| Final names and seller | Andrew confirms the store name for each record and the seller and copyright text. `OpenScreen` for iOS/iPadOS, `OpenScreenTV` for tvOS and Bierman Collective LLC as seller remain proposals. |
| Permitted signing | Andrew confirms whether existing cloud-managed distribution may be used and which, if any, matching provisioning profiles may be created. The coordinator first verifies signing eligibility and existing profiles for both IDs and reports any requirement for certificate creation or rotation, a new role or an access grant for separate approval. |

## Website and seller details

Website repository: `/Volumes/CrucialX10/andrewbierman/Code/bierman-collective-website`. Its existing app support page uses `admin@biermancollective.com`; config/site.ts uses `privacy@biermancollective.com`. The live general policy is https://biermancollective.com/privacy-policy . Proposed OpenScreen pages, consistent with the existing site route pattern:

- https://biermancollective.com/apps/openscreen/support
- https://biermancollective.com/apps/openscreen/privacy

These two app-specific routes are drafts, not verified live links. Use support/privacy Markdown drafts beside this document to implement them later. Do not substitute another app's policy. Proposed seller/copyright: Bierman Collective LLC / © 2026 Bierman Collective LLC; retain the repository's MIT copyright notices unchanged. Contact monitoring is not independently tested.

## Proposed account setup approval

“After the exact checks, approve registering any missing App IDs for **org.openscreen.browser** and **org.openscreen.receiver** under **Bierman Collective LLC**. Approve reusing confirmed matching App Store Connect records. For IDs without a reusable record, approve separate **OpenScreen (iOS/iPadOS)** and **OpenScreenTV (tvOS)** records as applicable. Add only app-required capabilities, with no speculative entitlements. Reuse the team's existing authorized cloud-managed distribution signing and create only matching provisioning profiles needed for the selected route. Prepare signed candidate artifacts locally on the SSD. These actions create persistent Apple identifier, app-record and profile records. Do not create or rotate certificates, add roles, grant permissions, upload builds or submit for review. Stop for exact approval if Apple requires any such additional action or if either identifier/name is unavailable.”

This is a concrete proposed approval request, not authorization already received. Separate app records are proposed because the reviewed binaries have distinct bundle identifiers; do not silently change them to pursue a unified product. Suggested local SKU values are `openscreen-ios` and `openscreen-tvos`, subject to existing-record/uniqueness checks. App-record primary language proposal is English (U.S.), matching current UI/copy. Neither value has been entered in Apple systems. Cloud signing access is evidenced; actual signing and any automatic certificate creation/rotation remain unverified. No new local certificate should be requested by default.


Separate publishing decision, once page drafts are reviewed: approve publishing only the two OpenScreen support/privacy routes above on the existing Bierman Collective site, using the existing support and privacy contacts. No website publication is performed now. Final privacy labels, age/export answers, reviewer sample hosting and companion listing strategy remain distinct from signing permission. Current two bundle IDs must not be silently treated as one universal-purchase record.

## Smallest useful iPad check: 15 minutes, one sender + one TV

Why hardware is needed: verify real iOS Local Network permission, Bonjour discovery and background recovery. Simulator results cannot answer those questions. An iPad running iPadOS 18+ is sufficient; no purchase or second phone is needed for this first pass.

Before starting: obtain stability clearance, reserve one lane, wake the known Apple TV, connect it and the iPad to the same trusted LAN as the fixture Mac, and verify existing signing/install eligibility. Use ordinary existing installation mechanisms; do not enroll a device, change Developer Mode, reset trust or grant unexpected permissions silently. Use only owned fixtures from the portable package. No CUA/XCTest or new build until the stability pause is lifted.

1. Open the receiver, then OpenScreen on iPad. Start the fixture server with `--lan`; use the Mac's LAN address. Trigger Nearby TVs and handle the expected Local Network permission as the device owner. Record whether TV appears within 30 seconds. If absent, stop and retain status/logs; no network/privacy resets.
2. Select TV, Decline once with the remote: iPad must remain unapproved and playback stopped. Retry and Allow. Play the eight-second owned MP4; confirm moving video/audio and Pause/Play.
3. Disconnect/reconnect: remembered trust must work without a new approval. Background iPad for 15 seconds, return, and check controls/status without duplicate playback.
4. Forget the TV, reconnect, and confirm approval is required again. Exit Multiview if used, pause TV playback and stop fixture server. Record model/OS, build/source, each result and any error; avoid private URLs or pairing secrets.

A pass unlocks a separate short HLS/four-tile/queue and receiver-remote check. Two-controller selective revocation, physical Cast/AirPlay, accessibility and final screenshots still require their own evidence; this first pass does not imply those passed. Stop immediately on crash/resource pressure and preserve data.
