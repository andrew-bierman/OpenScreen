# OpenScreen store listing drafts

Listing and evidence review dated 2026-12-15 against source `997f53f`. The questionnaire answers and final captures await the evidence below. **Single universal listing:** App Store Connect already has one universal record (App ID `6849687990`, bundle ID `com.biermancollective.openscreen.app`, `IOS 1.0` + `TV_OS 1.0`); the older separate tvOS record (`6849688708`, `com.biermancollective.openscreen.tv`) is the one to stop using. The two-record framing below is superseded — see the [universal listing checklist](UNIVERSAL-LISTING.md#what-store-materials-draftmd-still-says-vs-what-is-superseded) for what is superseded, the tvOS display name `OpenScreen TV`, icon/screenshot inventory and the App Store Connect steps Andrew must do.

## iPhone and iPad platform (draft copy for the universal record)

| Field | Proposed value |
| --- | --- |
| Name | OpenScreen |
| Subtitle | Browse and watch web video |
| Keywords | browser,video,player,tabs,bookmarks,playback,tv,streaming,private |
| App record | iOS/iPadOS, `com.biermancollective.openscreen.app`, proposed SKU `openscreen-ios`, English (U.S.) |
| Configured version/build | set by the version tag / App Store Connect's highest + 1, iOS and iPadOS 18.0 minimum |
| App display name | OpenScreen |
| Support and privacy | Support: `https://github.com/andrew-bierman/OpenScreen/issues` · Privacy: `https://biermancollective.com/privacy-policy` ([Page dispositions](#openscreen-page-dispositions)) |

### Description draft

OpenScreen is a clean, private web browser for iPhone and iPad built around watching web video effortlessly. Browse with tabs, bookmarks, and private mode, detect supported video on a page, and play it right on your device.

Ready for the big screen? Open the companion OpenScreen TV app on your Apple TV on the same Wi-Fi network, allow Local Network access on your iPhone or iPad, pick your Apple TV under Nearby TVs, and approve the one-time connection prompt on your TV.

Private by design: no accounts, no tracking, and no cloud servers. Playback depends on the website and media format; please watch only content you have permission to access. Media requiring browser sign-in or DRM may not play through the TV receiver.

## Apple TV platform (draft copy for the universal record)

| Field | Proposed value |
| --- | --- |
| Name | OpenScreen TV |
| Subtitle | Play video from OpenScreen |
| Keywords | receiver,video,playback,companion |
| App record | tvOS (`TV_OS 1.0`) on the universal record, Bundle ID `com.biermancollective.openscreen.app` (ASC App ID `6849687990`), English (U.S.) |
| Configured version/build | set by the version tag / App Store Connect's highest + 1, tvOS 18.0 minimum |
| App display name | OpenScreen TV |
| Support and privacy | Support: `https://github.com/andrew-bierman/OpenScreen/issues` · Privacy: `https://biermancollective.com/privacy-policy` ([Page dispositions](#openscreen-page-dispositions)) |

### Description draft

OpenScreen TV turns your Apple TV into a private companion screen for web video sent from the OpenScreen app on your iPhone or iPad over your local Wi-Fi network.

Open OpenScreen TV, allow Local Network access in OpenScreen on your iPhone or iPad, select your Apple TV under Nearby TVs, and choose Allow on your TV to approve the connection. Once connected, control playback right from your Apple TV remote.

No accounts, no cloud relay, and no tracking. Please play only video you have permission to access.

### Claims to check on the candidates

The project defines the bundle IDs, display names, versions and separate dependency graphs. The copy above describes the intended native route and is validated by automated simulator/E2E tests (or shipped blind where physical-LAN behavior is outside simulator scope). Keep HLS, queue, Multiview, AirPlay and Google Cast claims out of the public descriptions until each advertised route or capability has its own qualification receipt. Keep HD/4K playback claims out of this scope. [XcodeGen project](../project.yml), [release checklist](RELEASE-CHECKLIST.md), [Apple Local Network privacy guidance](https://developer.apple.com/documentation/technotes/tn3179-understanding-local-network-privacy)

## Store identity and owner decisions

The [account review](RELEASING.md) covers both current and historical IDs. No visible app record matched. Identifier registration and profile eligibility remain unresolved.

| Pending field | Prerequisite and next action | Owner |
| --- | --- | --- |
| Team, bundle IDs and record strategy | Confirm Bierman Collective LLC. Use authorized read-only access to look up records tied to each exact bundle ID. Confirm reuse of any corresponding record or approve the specific missing record and App ID before creation. | Andrew and Apple account owner |
| Listing names, language and SKUs | Check the single universal listing name for clearance and availability. The record's name has been called "OpenScreen TV" and "OpenScreen Browser" in issue #15; final name is Andrew's call in App Store Connect, while the tvOS build display name is `OpenScreen TV`. Confirm English (U.S.). | Andrew |
| Seller and copyright | Verify the seller shown by the selected Apple account. Confirm Bierman Collective LLC and proposed © 2026 Bierman Collective LLC as separate store inputs. Existing MIT notices apply to the repository and packaged code. | Andrew |
| Territories | After reviewing regional age and export requirements and availability of both companion records, approve a territory list for each record with compatible availability for the sender and receiver. | Andrew |
| Version and signing | After confirming the records, check that the proposed version/build pair is usable and approve only the required persistent setup and eligible signing route. Confirm access to the existing authorized cloud-managed signing route before preparing candidates. | Andrew and release owner |
| Public contacts | **Cleared**: Support routes to `https://github.com/andrew-bierman/OpenScreen/issues` and Privacy Policy to `https://biermancollective.com/privacy-policy` (no manual contact-monitoring gate). | Cleared |
| Reviewer access | Automated CI/E2E tests cover playback/approval or release ships blind; no manual hardware QA gate. Include owned sample URL in ASC review notes if needed. [External reviewer walkthrough](REVIEWER.md#external-reviewer-access) | Release automation |

## Age, export and SDK evidence

Source observations checked on 2026-12-10. The corrected unsigned archive baseline is commit `b33c4d1`. Commit `b5567b7` records the two Xcode aggregate report checks and the receipt `artifacts/release-b33c4d1/privacy-report-verification.json`. Candidate checks refer to the matching signed build for each platform. [Verification log](VERIFICATION.md), [privacy worksheet](PRIVACY-RECONCILIATION.md#candidate-disposition-by-platform)

| Input | Observed behavior and source | Pending decision and next action |
| --- | --- | --- |
| iPhone/iPad age | The address field and WKWebView accept user-selected HTTP/HTTPS sites without a site allowlist. Treat unrestricted web access as a draft **Yes**. [Browser implementation](../Apps/iOS/Browser/BrowserTab.swift), [Apple age-rating definitions](https://developer.apple.com/help/app-store-connect/reference/app-information/age-ratings-values-and-definitions/) | Andrew reviews the candidate and remaining content descriptors and confirms the resulting App Store Connect rating for the selected territories. |
| Apple TV age | The receiver target plays a selected media URL sent by the companion. Its shipped target has no web navigation interface. Draft **No** for unrestricted web access on the separate TV record. The receiver can still play user-selected media. [Receiver host](../Apps/tvOS/ReceiverHost.swift), [target definition](../project.yml), [Apple age-rating definitions](https://developer.apple.com/help/app-store-connect/reference/app-information/age-ratings-values-and-definitions/) | Andrew checks the receiver candidate and completes its own content descriptors, taking companion-selected playback into account. |
| Export, both apps | Native pairing uses Network.framework TLS, Security/Keychain for EC identity keys and remembered trust, and SHA-256 certificate fingerprints. Swift Certificates 1.21.0, Swift ASN.1 1.7.3 and Swift Crypto 4.5.2 are pinned for both targets. The Apple runtime assessment distinguishes CryptoKit-backed use from source shipped with Swift Crypto. iOS additionally loads GoogleCast 4.8.6 and its GTMSessionFetcher 3.5.0 dependency. [TLS implementation](../Apps/SharedReceiver/SecureReceiverChannel.swift), [identity implementation](../Apps/SharedReceiver/DeviceIdentity.swift), [dependency lock](../Dependencies/Package.resolved), [pairing dependency assessment](../Research/pairing-library-assessment.md) | **Cleared** — owner export-compliance sign-off complete (`ITSAppUsesNonExemptEncryption = false` in both plists). Complete the ASC export questionnaire during app record submission. [Apple export process](https://developer.apple.com/help/app-store-connect/manage-app-information/overview-of-export-compliance/), [Apple documentation guidance](https://developer.apple.com/help/app-store-connect/manage-app-information/determine-and-upload-app-encryption-documentation/) |
| iPhone/iPad privacy and SDK | The unsigned archive report retains Device ID, Other Diagnostic Data and Product Interaction, each declared unlinked and nontracking for Analytics and App Functionality. The app disables Cast discovery diagnostics and console/file SDK logging. [App configuration](../Apps/iOS/Cast/GoogleCastRuntime.swift), [Google Cast options](https://developers.google.com/cast/docs/reference/ios/interface_g_c_k_cast_options), [privacy worksheet](PRIVACY-RECONCILIATION.md#candidate-disposition-by-platform) | **Cleared** — owner signed off on App Privacy ("Data Not Collected" / all Nos — no user data stored or sold; `https://biermancollective.com/privacy-policy`). Complete the ASC privacy questionnaire during app record submission. [Cast notices](../Licenses/cast/README.md), [Google Cast terms](https://developers.google.com/cast/docs/terms/) |
| Apple TV privacy and SDK | The standalone unsigned receiver archive had six manifests with no declared collection and a valid blank Xcode report. Its target carries pairing dependencies and no Cast SDK. [Verification log](VERIFICATION.md), [target definition](../project.yml) | **Cleared** — owner signed off on App Privacy ("Data Not Collected" / all Nos — no user data stored or sold; `https://biermancollective.com/privacy-policy`). Complete the ASC privacy questionnaire during app record submission. [Pairing notices](../Licenses/pairing/README.md), [Apple app privacy guidance](https://developer.apple.com/app-store/app-privacy-details/) |

## Screenshot plan and reviewer handoff

The [framed drafts](app-store/screenshots) use real Debug simulator screens, retaken on December 20, 2026 with Xcode 27.3 (build 27C47) on the iOS and tvOS 27.3 simulators. The Tabs panel has an opaque background, so the page does not show through it. They show the browser, tabs and private mode on iPhone 17 Pro Max and iPad Pro 13-inch (M5), plus the connection screen on Apple TV 4K at 1080p. The receiver status reflects its own UI. It does not prove that another device can discover or pair with it. See [regeneration and review](../CONTRIBUTING.md#app-store-screenshot-drafts). The older captures below are historical references.

Use owned fixtures, native captures and the matching candidate. For each final image record filename or receipt, date, device/OS, pixel dimensions, bundle ID, version/build and source revision. Examples below match Apple's published sizes as checked on 2026-12-10. Recheck the applicable slots at capture time. [Apple screenshot specifications](https://developer.apple.com/help/app-store-connect/reference/app-information/screenshot-specifications/), [owned media fixtures](../Fixtures/README.md)

| Device | Intended screenshots and example size | Existing evidence and pending action |
| --- | --- | --- |
| iPhone | Browser/media discovery, active local playback and Nearby TVs with the approved receiver. Large-display portrait example 1320 × 2868. | Debug source image 1206 × 2622 shows the owned fixture before inline playback. After the iPhone candidate and native route qualify, capture the active states at a supported native size. |
| iPad | Tablet browser/media discovery, active local playback and Nearby TVs with the approved receiver. 13-inch portrait example 2064 × 2752. | Debug image 2064 × 2752 contains an unrelated app-return breadcrumb. After the iPad candidate and native route qualify, recapture with a clean status bar and approved receiver. |
| Apple TV | Approved receiver and playback controls, with a Multiview image conditional on separate qualification. 1920 × 1080 or 3840 × 2160. | Debug UI attachment exports at 3840 × 2160 document fixture rendering. After the matching TV candidate and native route qualify, capture approved single playback and controls. Capture Multiview only after its follow-up pass. |

Automated simulator captures ([framed drafts](app-store/screenshots)) and CI/E2E validation replace any manual physical Apple TV + iPad hardware QA gate. Verify that any updated images show owned content and contain no private names, private URLs or debug UI. The earlier 368 × 800 phone and 551 × 800 tablet images are previews. Capture at native resolution. [Qualification policy](release/APPROVAL-AND-HARDWARE.md), [Debug screenshot receipt summary](VERIFICATION.md#release-resource-closeout-2026-10-19), [reviewer walkthrough](REVIEWER.md)

## OpenScreen page dispositions

Both listings use the canonical Bierman Collective URLs: Support URL [https://github.com/andrew-bierman/OpenScreen/issues](https://github.com/andrew-bierman/OpenScreen/issues) and Privacy Policy URL [https://biermancollective.com/privacy-policy](https://biermancollective.com/privacy-policy). Privacy ("Data Not Collected" / all Nos), export-compliance, and support/privacy URL sign-off are cleared (no manual legal or contact-monitoring gate). The dedicated [support](release/support.md) and [privacy](release/privacy.md) drafts remain historical reference.
