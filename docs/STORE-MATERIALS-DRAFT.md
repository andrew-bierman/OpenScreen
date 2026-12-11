# Store materials — owner review required

Local draft only. Nothing in this file has been published or submitted. Do not submit placeholders or unqualified physical-route claims.

## Identity and listing

- Name: OpenScreen (working name; final clearance/ownership decision remains open).
- Subtitle: Browse and play web video
- Keywords: browser,video,player,queue,bookmarks,multiview
- Version/build currently configured: 1.0.0 / 1 for both apps.
- Support URL: `https://biermancollective.com/support`
- Privacy URL: `https://biermancollective.com/privacy-policy`
- Support contact, copyright owner/year and territories: Bierman Collective LLC (admin@biermancollective.com / privacy@biermancollective.com); owner confirms territories.
- Bundle identifiers: `com.biermancollective.openscreen.app` (iOS/iPadOS) and `com.biermancollective.openscreen.tv` (tvOS).
- Export compliance: `ITSAppUsesNonExemptEncryption` set to `false` (`NO`) in both Info.plists.

Description draft:

OpenScreen brings a native browser and video controls to iPhone and iPad. Browse websites, keep tabs and bookmarks, and discover supported video sources. Play on your device or choose an available TV route.

The separate OpenScreenTV app provides an Apple TV receiver with on-TV connection approval, queue controls and up to four video tiles with one selected audio track. Both devices must be on the same local network.

Playback depends on the website, media format and receiving device. Videos requiring browser credentials, DRM or browser-local playback may not work on a TV. OpenScreen does not bypass subscriptions or content restrictions. Use only content you are authorized to access.

Do not turn those capabilities into verified hardware/support promises before the release gates pass. Other native receiver families, subtitles, a relay service and HD/4K Multiview qualification are not part of this release claim.

See [PRIVACY-RECONCILIATION.md](PRIVACY-RECONCILIATION.md) for the per-dependency declarations, actual app data flows and draft label worksheet.

## Privacy page draft

OpenScreen does not require an account and has no app-operated backend or analytics service. Browsing history and bookmarks are stored locally. Private tabs use nonpersistent website storage and do not add browsing history or bookmarks. Private browsing does not hide activity from websites, network operators or receiving devices.

Websites you visit receive normal web requests and may use their own cookies and tracking. When you select TV playback, the media address is sent to the receiver so it can fetch the media. The native TV integration does not forward browser cookies or credentials.

Native pairing identities and remembered devices are stored in Keychain. Forget controls remove remembered pairing trust. The Google Cast integration uses Google's SDK; app configuration disables its analytics logging and diagnostic logging. Its bundled privacy manifest nevertheless declares unlinked device IDs, diagnostics and product interaction for analytics/app functionality. Reconcile the final archive and applicable SDK behavior before answering the store privacy questionnaire. Do not claim Data Not Collected from app configuration alone.

Privacy contact: OWNER-APPROVED CONTACT REQUIRED. This draft is not a published privacy policy.

## Support page draft

Connecting: Keep OpenScreenTV visible and use the same local network. Select the TV under Nearby TVs, then approve on TV. On a physical iPhone/iPad, check Local Network access if discovery fails. tvOS has no equivalent Local Network privacy switch; do not instruct users to reset permissions or disable network protections.

Playback failure: Retry an authorized direct MP4 or HLS source. Browser cookies, DRM, expired links and unsupported codecs can prevent receiver playback. Pause/exit Multiview before ending a test. Use Forget and explicit approval when deliberately removing/replacing trust; do not bypass a changed-identity warning.

Reporting: Supply app version, device models/OS, route and reproducible steps to OWNER-APPROVED CONTACT REQUIRED. Do not include passwords, pairing material, private screenshots or signed media URLs.

## Reviewer and screenshots

[REVIEWER.md](REVIEWER.md) covers setup, owned content, approval/decline/timeout, reconnect/forget, queue/single/Multiview playback and recovery limits. It currently requires a local Mac fixture server. An external reviewer-accessible sample origin and a companion receiver installation path are not available; neither has been published or provisioned.

Original exported iPhone 368×800 and iPad 551×800 JPEGs are preview images, not submission screenshots. Native-resolution drafts now exist in artifacts/release-screenshots (1206×2622 iPhone and 2064×2752 iPad) and artifacts/release-tv-evidence (3840×2160 TV); they use the pre-packaging Debug build and still need final selection/capture. The iPad draft has an app-return breadcrumb; the iPhone browser draft has not started inline playback. Capture native-resolution fixture-only screens from the final candidate; do not upscale thumbnails. Required subjects: browser/media discovery, local playback, nearby-TV selection, approved receiver controls and actual TV Multiview. Avoid personal approval names and do not depict localhost testing as real discovery.

Check current [Apple screenshot specifications](https://developer.apple.com/help/app-store-connect/reference/app-information/screenshot-specifications/) when capturing. Current useful examples are iPhone 1320×2868, iPad 2064×2752, and TV 1920×1080. Final screenshot set must match enabled device families and the built UI.

## Owner/account decisions before distribution

- Confirm final product name, bundle IDs (`com.biermancollective.openscreen.app` / `com.biermancollective.openscreen.tv`), support contact, and published URLs (`https://biermancollective.com/support`, `https://biermancollective.com/privacy-policy`).
- Complete age-rating answers for unrestricted web navigation; do not guess a rating from the video-player feature alone.
- Determine export-compliance answers from the actual cryptography/dependency use; ITSAppUsesNonExemptEncryption is deliberately not guessed.
- Confirm distribution signing/profiles and companion availability. A local Apple Development identity is present; no local Apple Distribution identity was found. No credentials or profiles were created.
- Review SDK terms, attribution/source obligations and the final archive privacy report. Repository notices are an engineering inventory, not completed legal clearance.


## Read-only signing and recommended owner decisions (2026-10-19)

The default local codesigning identity inventory contains one valid Apple Development identity and no valid Apple Distribution or iPhone Distribution identity. Seven installed profiles were decoded read-only: three distribution profiles belong to unrelated app identifiers; none matches org.openscreen.browser or org.openscreen.receiver. Unexpired wildcard development profiles cover iOS and tvOS with registered-device lists, but their existence does not establish device eligibility, matching certificate/private-key access or distribution capability. No credential access prompt was granted.

Local manual distribution export is blocked by: a confirmed owning team; an accessible valid distribution certificate/private key for that team; matching iOS and tvOS distribution profiles for the final registered identifiers; and corresponding signing/export configuration. The project currently has empty DEVELOPMENT_TEAM and CODE_SIGNING_ALLOWED=NO. Existing cloud-managed signing availability/role permissions were not established, so absence of a local identity must not be presented as proof that the account lacks all distribution capability. Do not create assets or assume credentials from another product can be reused. No signing/export was attempted.

Recommended drafts based on this repository, requiring owner decisions:

| Field | Draft recommendation / remaining decision |
| --- | --- |
| Names | Keep OpenScreen and OpenScreenTV; owner confirms clearance and listing availability. |
| Subtitle | Browse and play web video (existing draft). |
| Bundle IDs | `com.biermancollective.openscreen.app` (iOS/iPadOS) and `com.biermancollective.openscreen.tv` (tvOS). |
| Version/build | `1.0.0 / 1` for both apps; confirm unused build/version before distribution. |
| Copyright | 2026 Bierman Collective LLC (or confirm legal store copyright holder and seller). |
| Contacts/URLs | Support: `https://biermancollective.com/support` (admin@biermancollective.com); Privacy: `https://biermancollective.com/privacy-policy` (privacy@biermancollective.com). |
| Companion distribution | Owner chooses and establishes access to both apps for reviewers; local fixtures alone are insufficient. |
| Privacy labels | Retain the three Cast categories as provisional unlinked/nontracking Analytics + App Functionality; approve only after SDK behavior and corrected reports are reconciled. |
| Age/export/territories | Owner completes unrestricted browsing and cryptography questionnaires and chooses territories; no numeric age rating or encryption exemption is guessed. |
