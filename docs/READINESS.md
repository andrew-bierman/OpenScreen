# OpenScreen readiness handoff

Refreshed 2026-10-19 America/Denver (2026-10-20 UTC). Source archives: b33c4d195c80c914f7ddec2e776f04afd1f6111a. Documentation base: b5567b7. No app source changes or rebuild required by this refresh.

## Ready locally

Both unsigned arm64 Release archives and corrected Xcode privacy reports are verified. Reviewer walkthrough, original synthetic MP4/HLS media, icon assets, license notices and platform privacy inventories are available. The portable reviewer-development ZIP contains the fixture server and media, documentation, original license and privacy PDFs; it contains no credentials, device identifiers, private screenshots or installable app. Start its server using `python3 scripts/serve-fixtures.py` from the extracted root. Use `--lan` only for the bounded physical test on a trusted network. This package does not replace a reviewer-accessible installation or public sample origin.

## Platform-specific draft listing

| Field | iPhone/iPad | Apple TV |
| --- | --- | --- |
| Name | OpenScreen | OpenScreenTV |
| Subtitle | Browse and play web video | Approved playback on Apple TV |
| Bundle ID | org.openscreen.browser | org.openscreen.receiver |
| Minimum OS | iOS/iPadOS 18 | tvOS 18 |
| Version/build | 0.1.0 / 1 | 0.1.0 / 1 |
| Primary role | Browser, media discovery and playback controller | Companion receiver requiring on-TV approval |
| Keywords draft | browser,video,player,queue,bookmarks,multiview | video,receiver,queue,multiview,player |
| Privacy draft | Three Cast categories, unlinked/nontracking; Analytics and App Functionality, pending owner SDK review | No collected-data declaration in corrected archive; final owner confirmation pending |

TV description draft: OpenScreenTV receives supported video selected in the separate OpenScreen app on iPhone or iPad. Approve new connections on your TV, control the playback queue, or view up to four video tiles with one selected audio track. Both devices must be on the same local network. A phone or tablet running OpenScreen is required to select media. Media compatibility depends on the source and receiver; browser credentials and DRM may prevent playback. Use only content you are authorized to access.

Phone description and shared privacy/support copy: STORE-MATERIALS-DRAFT.md. Do not describe TV as a standalone web browser or claim hardware qualification, 4K Multiview, subtitles or relay support. Distinct current bundle identifiers require an explicit owner decision on companion listing/distribution; do not assume a unified store record.

Support/privacy links are intentionally not fake URLs: OWNER_SUPPORT_HTTPS_URL and OWNER_PRIVACY_HTTPS_URL remain unprovided. Recommended paths on an owner-confirmed existing domain are `/openscreen/support` and `/openscreen/privacy`; no domain ownership, hosting, publication or availability is claimed. Reviewer sample origin and companion installation link must also be supplied before external review.

## Signing: existing assets before new credentials

Fresh read-only local inventory still finds one valid Apple Development identity, no valid local distribution identity, and no OpenScreen-specific installed profile. Unexpired wildcard development profiles exist for iOS and tvOS. They do not prove device eligibility or distribution capability.

Apple documents cloud-managed distribution through Xcode Organizer when a local distribution certificate is absent: https://developer.apple.com/help/account/certificates/cloud-managed-certificates/ . This is a supported alternative, not proof that this account/team is entitled or that these identifiers are registered. Existing cloud-managed signing eligibility, team membership and ownership of both identifiers must be read-only verified before deciding any new asset is needed. Automatic provisioning/signing may create or rotate assets; do not initiate it just to discover whether it works. No new credentials or access grants are authorized by this handoff.

## Shortest remaining decisions and gates

1. Confirm owning team and both final identifiers; inspect existing account cloud-signing access and app registrations. Choose existing permitted signing route. If missing, request only the exact asset/access change needed, with scope and reason. No certificate creation by default.
2. Confirm public product name, seller/copyright holder (repository draft: 2026 OpenScreen contributors), monitored support contact, privacy/support domain and reviewer distribution/sample delivery. Approve platform privacy answers and complete age/export questions; do not guess exemptions or numeric age rating.
3. Qualify native discovery and approval on the known physical TV plus one physical iPhone/iPad. This is the specific unavoidable reason to request an iPad: simulator results cannot qualify iOS Local Network permission, real Bonjour or background recovery. Do not request a second device until selective-revocation testing is scheduled.
4. Capture final candidate screenshots after functional qualification. Then validate signed artifacts using existing authorized assets. Submission remains a separate action.

## Bounded qualification after stability clearance

No UI automation, new build, simulator boot or device installation is started by this document. Coordinate one native lane with the storage owner; require internal free space above the existing 15 GiB guard and no competing job. Check swap/memory pressure and obtain explicit clearance after the recent ChatGPT/XCTAutomationSupport crashes; free disk alone is not a stability clearance.

First do a bounded read-only physical TV reachability check. If reachable, use the existing test and reviewer walkthrough for one pass: discovery, initial Decline then Allow, MP4/HLS, remembered reconnect, Forget, and background/foreground recovery on a physical sender. Reuse existing assets where valid; installation needs appropriate existing signing. Limit the first pass to 15 minutes, stop on crash/pressure/discovery failure, preserve logs, and normally shut down only the lane's unused simulator afterward. Do not reset privacy, pairing or network security. Add four-tile, selective revocation and physical Cast/AirPlay checks only after the primary path passes. Record results separately; no simulator pass substitutes for these gates.


## Account/site evidence update

Use Bierman Collective LLC as proposed release team. Existing coordinator audit confirms Account Holder/Admin and cloud-managed distribution access; exact identifier registration remains under read-only inspection. Existing site sources supply admin@biermancollective.com and privacy@biermancollective.com. General policy is live at https://biermancollective.com/privacy-policy . Proposed app-specific routes are /apps/openscreen/support and /apps/openscreen/privacy on that domain, not yet published. Concrete page drafts, narrowly scoped approval wording and the 15-minute iPad/TV pass are in [release/APPROVAL-AND-HARDWARE.md](release/APPROVAL-AND-HARDWARE.md). These findings replace the earlier wholly unspecified domain/contact/team placeholders; no assets or pages have been provisioned.


Exact identifier follow-up: the coordinator's official Developer App ID searches under Bierman Collective LLC found no org.openscreen.browser or org.openscreen.receiver. ASC name search found no OpenScreen record; differently named records and global identifier/name availability remain unverified. The approval document now proposes those two registrations and separate iOS/tvOS app records, with existing cloud signing and only required matching profiles. No account change was made.
