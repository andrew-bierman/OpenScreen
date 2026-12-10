# OpenScreen store listing drafts

Listing and evidence review dated 2026-12-10 against source `8a9aa5c`. The separate records, public identity, questionnaire answers and final captures await the decisions and evidence below.

## iPhone and iPad listing

| Field | Proposed value |
| --- | --- |
| Name | OpenScreen |
| Subtitle | Browse and play web video |
| Keywords | browser,video,player,tabs,bookmarks,playback |
| App record | iOS/iPadOS, `org.openscreen.browser`, proposed SKU `openscreen-ios`, English (U.S.) |
| Configured version/build | 0.1.0 / 1, iOS and iPadOS 18.0 minimum |
| App display name | OpenScreen |

**Description draft**

Browse the web on iPhone and iPad with tabs and bookmarks. Find supported video on a page and play it on your device.

To watch on Apple TV, open the separate OpenScreenTV app on the same local network. Allow Local Network access on your iPhone or iPad, choose the receiver under Nearby TVs, and approve the connection on Apple TV.

Playback depends on the website and media format. Use video you have permission to access. Media that requires browser credentials or DRM may be unavailable through the receiver.

## Apple TV listing

| Field | Proposed value |
| --- | --- |
| Name | OpenScreenTV |
| Subtitle | Play video from OpenScreen |
| Keywords | receiver,video,playback,companion |
| App record | tvOS, `org.openscreen.receiver`, proposed SKU `openscreen-tvos`, English (U.S.) |
| Configured version/build | 0.1.0 / 1, tvOS 18.0 minimum |
| App display name | OpenScreen in the current build |

**Description draft**

OpenScreenTV receives compatible video selected in the OpenScreen app on iPhone or iPad. It requires that companion app on the same local network.

Open OpenScreenTV, then allow Local Network access for OpenScreen on your iPhone or iPad. Select the Apple TV under Nearby TVs and choose Allow on the Apple TV prompt to approve the connection. Use the TV remote to control playback.

The Local Network permission belongs to the sender. The Allow prompt in OpenScreenTV authorizes pairing. Use video you have permission to access.

### Claims to check on the candidates

The project defines the bundle IDs, display names, versions and separate dependency graphs. The copy above describes the intended native route and remains provisional until the matching candidates demonstrate discovery, permission, approval and owned MP4 playback on physical devices. Keep HLS, queue, Multiview, AirPlay and Google Cast claims out of the public descriptions until each advertised route or capability has its own qualification receipt. Keep HD/4K playback claims out of this scope. [XcodeGen project](../project.yml), [release checklist](RELEASE-CHECKLIST.md), [Apple Local Network privacy guidance](https://developer.apple.com/documentation/technotes/tn3179-understanding-local-network-privacy)

## Store identity and owner decisions

The 2026-10-20 coordinator audit found no exact App IDs under the proposed Bierman Collective LLC team and no OpenScreen name match in App Store Connect across All Types and All Statuses. The receipt also records existing cloud-managed distribution signing access. The name search leaves differently named records unresolved. The earlier 2026-10-19 local inventory found one Apple Development identity, no local distribution identity and no matching distribution profiles. These scoped findings precede this draft. Sources are commits `4dba34e` and `b56eaa5` and the receipt indexed in the approval notes. [Approval and hardware notes](release/APPROVAL-AND-HARDWARE.md), [release checklist](RELEASE-CHECKLIST.md)

| Pending field | Prerequisite and next action | Owner |
| --- | --- | --- |
| Team, bundle IDs and record strategy | Confirm Bierman Collective LLC. Use authorized read-only access to look up records tied to each exact bundle ID. Confirm reuse of any corresponding record or approve the specific missing record and App ID before creation. | Andrew and Apple account owner |
| Listing names, language and SKUs | Check the two proposed names for clearance and availability and the SKUs for uniqueness. Confirm OpenScreen / OpenScreenTV, English (U.S.) and whether the receiver's built display name should match the listing. | Andrew |
| Seller and copyright | Verify the seller shown by the selected Apple account. Confirm Bierman Collective LLC and proposed © 2026 Bierman Collective LLC as separate store inputs. Existing MIT notices apply to the repository and packaged code. | Andrew |
| Territories | After reviewing regional age and export requirements and availability of both companion records, approve a territory list for each record with compatible availability for the sender and receiver. | Andrew |
| Version and signing | After confirming the records, check that the proposed version/build pair is usable and approve only the required persistent setup and eligible signing route. Confirm access to the existing authorized cloud-managed signing route before preparing candidates. | Andrew and release owner |
| Support URL and contact, both listings | Approve the proposed `https://biermancollective.com/apps/openscreen/support` and `admin@biermancollective.com`, authorize publication of the app-specific page, then verify the intended HTTPS page and contact as a public visitor. [Support draft](release/support.md) | Andrew and site owner |
| Privacy URL and contact, both listings | Reconcile candidate privacy answers first. Approve the proposed `https://biermancollective.com/apps/openscreen/privacy` and `privacy@biermancollective.com`, authorize publication, then verify the intended HTTPS page and contact as a public visitor. [Privacy draft](release/privacy.md) | Andrew and site owner |
| Reviewer access | Approve an external origin for the owned MP4/HLS and an install path for the matching receiver. Verify sample playback, installation and the approval flow from the intended reviewer context. [Reviewer guide](REVIEWER.md) | Andrew and release owner |

## Age, export and SDK evidence

Source observations checked on 2026-12-10. The corrected unsigned archive baseline is commit `b33c4d1`. Commit `b5567b7` records the two Xcode aggregate report checks and the receipt `artifacts/release-b33c4d1/privacy-report-verification.json`. Candidate checks refer to the matching signed build for each platform. [Verification log](VERIFICATION.md), [privacy worksheet](PRIVACY-RECONCILIATION.md)

| Input | Observed behavior and source | Pending decision and next action |
| --- | --- | --- |
| iPhone/iPad age | The address field and WKWebView accept user-selected HTTP/HTTPS sites without a site allowlist. Treat unrestricted web access as a draft **Yes**. [Browser implementation](../Apps/iOS/Browser/BrowserTab.swift), [Apple age-rating definitions](https://developer.apple.com/help/app-store-connect/reference/app-information/age-ratings-values-and-definitions/) | Andrew reviews the candidate and remaining content descriptors and confirms the resulting App Store Connect rating for the selected territories. |
| Apple TV age | The receiver target plays a selected media URL sent by the companion. Its shipped target has no web navigation interface. Draft **No** for unrestricted web access on the separate TV record. The receiver can still play user-selected media. [Receiver host](../Apps/tvOS/ReceiverHost.swift), [target definition](../project.yml), [Apple age-rating definitions](https://developer.apple.com/help/app-store-connect/reference/app-information/age-ratings-values-and-definitions/) | Andrew checks the receiver candidate and completes its own content descriptors, taking companion-selected playback into account. |
| Export, both apps | Native pairing uses Network.framework TLS, Security/Keychain for EC identity keys and remembered trust, and SHA-256 certificate fingerprints. Swift Certificates 1.21.0, Swift ASN.1 1.7.3 and Swift Crypto 4.5.2 are pinned for both targets. The Apple runtime assessment distinguishes CryptoKit-backed use from source shipped with Swift Crypto. iOS additionally loads GoogleCast 4.8.6 and its GTMSessionFetcher 3.5.0 dependency. [TLS implementation](../Apps/SharedReceiver/SecureReceiverChannel.swift), [identity implementation](../Apps/SharedReceiver/DeviceIdentity.swift), [dependency lock](../Dependencies/Package.resolved), [pairing dependency assessment](../Research/pairing-library-assessment.md) | Release owner inventories both candidate binaries, including linked crypto and the Cast binary's encryption details from its vendor. Andrew determines the correct Apple questionnaire answers and documentation for the approved territories. Keep `ITSAppUsesNonExemptEncryption` unset pending that decision. [Apple export process](https://developer.apple.com/help/app-store-connect/manage-app-information/overview-of-export-compliance/), [Apple documentation guidance](https://developer.apple.com/help/app-store-connect/manage-app-information/determine-and-upload-app-encryption-documentation/) |
| iPhone/iPad privacy and SDK | The unsigned archive report retains Device ID, Other Diagnostic Data and Product Interaction, each declared unlinked and nontracking for Analytics and App Functionality. The app disables Cast discovery diagnostics and console/file SDK logging. The setting and manifest describe different evidence and do not establish actual network collection. [App configuration](../Apps/iOS/Cast/GoogleCastRuntime.swift), [Google Cast options](https://developers.google.com/cast/docs/reference/ios/interface_g_c_k_cast_options), [privacy worksheet](PRIVACY-RECONCILIATION.md) | Release owner reconciles the candidate report with shipped SDK behavior. Andrew approves the disclosure and reviews the Cast binary SDK terms and required notices against the actual bundle before distribution. [Cast notices](../Licenses/cast/README.md), [Google Cast terms](https://developers.google.com/cast/docs/terms/) |
| Apple TV privacy and SDK | The standalone unsigned receiver archive had six manifests with no declared collection and a valid blank Xcode report. Its target carries pairing dependencies and no Cast SDK. [Verification log](VERIFICATION.md), [target definition](../project.yml) | Release owner repeats the independent candidate and notices inspection and checks observed receiver data flows. Andrew approves the receiver answers. If record strategy changes to shared disclosures, reconcile the union of shipped platform behavior. [Pairing notices](../Licenses/pairing/README.md), [Apple app privacy guidance](https://developer.apple.com/app-store/app-privacy-details/) |

## Screenshot plan and reviewer handoff

Use owned fixtures, native captures and the matching candidate. For each final image record filename or receipt, date, device/OS, pixel dimensions, bundle ID, version/build and source revision. Examples below match Apple's published sizes as checked on 2026-12-10. Recheck the applicable slots at capture time. [Apple screenshot specifications](https://developer.apple.com/help/app-store-connect/reference/app-information/screenshot-specifications/), [owned media fixtures](../Fixtures/README.md)

| Device | Intended screenshots and example size | Existing evidence and pending action |
| --- | --- | --- |
| iPhone | Browser/media discovery, active local playback and Nearby TVs with the approved receiver. Large-display portrait example 1320 × 2868. | Debug source image 1206 × 2622 shows the owned fixture before inline playback. After the iPhone candidate and native route qualify, capture the active states at a supported native size. |
| iPad | Tablet browser/media discovery, active local playback and Nearby TVs with the approved receiver. 13-inch portrait example 2064 × 2752. | Debug image 2064 × 2752 contains an unrelated app-return breadcrumb. After the iPad candidate and native route qualify, recapture with a clean status bar and approved receiver. |
| Apple TV | Approved receiver and playback controls, with a Multiview image conditional on separate qualification. 1920 × 1080 or 3840 × 2160. | Debug UI attachment exports at 3840 × 2160 document fixture rendering. After the matching TV candidate and native route qualify, capture approved single playback and controls. Capture Multiview only after its follow-up pass. |

The release owner first needs stability clearance, an authorized signing/install path, a reachable physical Apple TV and eligible sender devices. Record the matching candidate identities and route results before scheduling captures. Verify that the images show owned content and contain no private names, private URLs or debug UI. The earlier 368 × 800 phone and 551 × 800 tablet images are previews. Capture at native resolution. [Qualification procedure](release/APPROVAL-AND-HARDWARE.md), [Debug screenshot receipt summary](VERIFICATION.md#release-resource-closeout-2026-10-19), [reviewer walkthrough](REVIEWER.md)

## Privacy page draft

OpenScreen does not require an account and has no app-operated backend or analytics service. Browsing history and bookmarks are stored locally. Private tabs use nonpersistent website storage and do not add browsing history or bookmarks. Websites, network operators and receiving devices may still see activity.

Websites you visit receive normal web requests and may use their own cookies and tracking. When you select TV playback, the media address is sent to the receiver so it can fetch the media. The native TV integration does not forward browser cookies or credentials.

Native pairing identities and remembered devices are stored in Keychain. Forget controls remove remembered pairing trust. The Google Cast integration uses Google's SDK. See the SDK evidence above for the provisional disclosures. The proposed privacy contact and approval steps are recorded under Store identity and owner decisions.

## Support page draft

Connecting. Keep OpenScreenTV visible and use the same local network. Select the TV under Nearby TVs, then approve on TV. On a physical iPhone or iPad, check Local Network access if discovery fails.

Playback failure. Retry an authorized direct MP4 or HLS source. Browser cookies, DRM, expired links and unsupported codecs can prevent receiver playback. Pause or exit Multiview before ending a test. Use Forget and explicit approval when intentionally replacing trust. If there is a changed-identity warning, verify the receiver's identity before approving the replacement.

Reporting. Supply app version, device models and OS versions, route and reproducible steps to the approved support contact. Keep passwords, pairing material, private screenshots and signed media URLs out of reports.
