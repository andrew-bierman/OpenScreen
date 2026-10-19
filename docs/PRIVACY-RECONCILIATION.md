# Privacy reconciliation and draft store answers

2026-10-19. This is an engineering draft, not a submitted questionnaire or proof of SDK network behavior. Scope: current pinned dependencies and app source, plus Debug and unsigned Release archive manifests. The 2026-10-19 archives at b1d170b contain no test plug-ins; repeat against the final signed distribution candidate.

## Data flow and retention

| Flow | Data and destination | Retention / proposed treatment |
| --- | --- | --- |
| Browsing | User-entered URL and normal WebKit requests go to user-chosen sites and their resources | Regular website storage persists in WebKit; private tabs use nonpersistent storage. Not sent to an app-operated backend. Websites have their own practices; private mode is not anonymity. |
| Library | Sanitized URL/title bookmarks and history in app-local UserDefaults | No private-tab writes; history bounded to 200 records. Local-only storage is not off-device collection by the developer. Own required reason CA92.1 is declared. |
| Native TV discovery | Bonjour service name and public receiver certificate fingerprint advertised on LAN | Discovery identity, not a secret. Do not treat it as anonymous merely because it is local. |
| Native TV approval | Certificate identity, generic sender name “OpenScreen phone”, public fingerprint, approval messages over mutual TLS | Private identity and remembered pins in Keychain; Forget removes remembered trust. No developer server receives them. |
| Native playback | Exact selected media URL/title and commands go to selected TV; TV fetches from media host | Phone sources/TV queue are ephemeral. URL query tokens may be necessary for playback and are transmitted to the selected receiver; app-native path does not forward browser cookies/headers. Private playback may continue on TV after the phone private session closes. |
| Google Cast | Nonprivate progressive/HLS selected URL to selected Cast receiver through Google's SDK; generic metadata title | Private sources rejected; receiver/session SDK behavior is separate from app-owned storage. No claim of zero SDK data transmission. |
| Local/AirPlay | AVPlayer requests selected media; system route handles AirPlay | Source/receiver sees ordinary network requests. No app-operated relay or analytics endpoint. |
| Filters/cleanup | Bundled declarative filters and selected content-scope script | No app-operated filter telemetry/backend. Filter provenance and licenses packaged. |

## Pinned dependency declarations

| Component | Declared collection | Required-reason API declarations |
| --- | --- | --- |
| App iOS | No app-operated collection service or tracking code found; app manifest declares tracking false | UserDefaults CA92.1 |
| App tvOS | No app-operated collection service or tracking code found; app manifest declares tracking false | No own-code category found |
| GoogleCast 4.8.6 | Device ID, Other Diagnostic Data, Product Interaction; each unlinked, not tracking, purposes Analytics and App Functionality | File Timestamp C617.1; UserDefaults C56D.1 and CA92.1 |
| GTMSessionFetcher 3.5.0 Core/Full | Empty collection lists, tracking false | Core UserDefaults CA92.1; Full empty |
| Swift Crypto 4.5.2 resource bundles | Empty collection lists, tracking false | Empty API lists in inspected bundles |
| Swift Certificates 1.21.0 / ASN.1 1.7.3 | No independent collection behavior found in their certificate/DER use; no standalone manifest found in the inspected app | Do not infer manifest coverage of unrelated code from this bounded use |

The existing Debug app contains test plug-ins and duplicate dependency resources; it is not an archive deliverable. The manifest inspection is evidence of declarations, not packet capture. Unsigned Release archive inspection now confirms no test bundles and all expected privacy resources: nine manifests on iOS, six on tvOS. Cast/GTMSessionFetcher/Crypto declarations match this inventory. Evidence: artifacts/release-20261019/inspection.json. This does not substitute for the Xcode aggregate privacy report or SDK traffic verification.

## Analytics switch versus privacy labels

`GoogleCastRuntime.makeOptions()` sets `disableAnalyticsLogging = true` before context initialization. Console/file SDK logging is also disabled. Google's [GCKCastOptions documentation](https://developers.google.com/cast/docs/reference/ios/interface_g_c_k_cast_options) describes this option specifically as disabling diagnostic collection intended to improve discovery reliability. It does not establish that every collection category or receiver-side service behavior in the SDK manifest is disabled. Do not delete or edit the vendor manifest to force a preferred label.

[Apple's privacy guidance](https://developer.apple.com/app-store/app-privacy-details/) requires considering third-party partners and distinguishes on-device processing from collection. [Apple's SDK guidance](https://developer.apple.com/app-store/user-privacy-and-data-use/) explains that Xcode combines manifests for distribution review.

Draft iOS label worksheet, conservatively retaining vendor declarations until release evidence supports a narrower answer:

| Store data type | Linked to identity | Tracking | Declared purposes | Decision status |
| --- | --- | --- | --- | --- |
| Identifiers → Device ID | No per SDK declaration | No per SDK declaration | Analytics, App Functionality | Draft; reconcile release SDK/configuration |
| Diagnostics → Other Diagnostic Data | No per SDK declaration | No per SDK declaration | Analytics, App Functionality | Discovery diagnostic collection disabled by app; do not assume that excludes all diagnostics |
| Usage Data → Product Interaction | No per SDK declaration | No per SDK declaration | Analytics, App Functionality | Draft; reconcile release SDK/configuration |

No app account/contact/location/advertising data collection was found in the reviewed app-owned code. This is not evidence about arbitrary websites. Do not add local history as developer-collected browsing history merely because it is stored on the device. Do not submit an unqualified Data Not Collected answer while the Cast declarations remain unreconciled. Conversely, do not treat a broad SDK declaration as measured collection by this configuration: the worksheet is deliberately pending owner review and final archive evidence.

Draft standalone tvOS answer: no developer/partner collection identified in the reviewed native receiver scope; unsigned Release dependency inventory verified; final signed candidate and owner approval remain pending. If iOS/tvOS share a store product's privacy answers, reconcile the union of shipped platform behavior rather than using the narrower receiver answer for the phone app.

## Exact owner fields still missing

| Field | Placeholder only — do not publish |
| --- | --- |
| Final name/brand clearance | OpenScreen remains the working name; existing original screen/play mark used for icons |
| Privacy policy URL | OWNER_PRIVACY_HTTPS_URL — must host the approved privacy text and contact |
| Support URL | OWNER_SUPPORT_HTTPS_URL — must provide actual support/contact information |
| Support/privacy contact | OWNER_SUPPORT_EMAIL_OR_FORM — no address inferred from local accounts |
| Reviewer sample URL | REVIEWER_OWNED_MEDIA_HTTPS_ORIGIN — none deployed; local Mac fixture origin is only for development |
| Companion access | REVIEWER_TV_INSTALLATION_INSTRUCTIONS — account/distribution path not established |
| Store identity | Owner confirmation of bundle IDs, copyright identity/year and territories |

Listing and page copy are ready in STORE-MATERIALS-DRAFT.md. These decisions do not block local builds, resource validation or independent tests. Export-compliance/age-rating answers also remain owner decisions based on the final app; no cryptography exemption is assumed.


## Xcode aggregate report follow-up

Xcode Organizer generated `artifacts/release-20261019/OpenScreen-PrivacyReport.pdf` and `OpenScreenTV-PrivacyReport.pdf` from the unchanged unsigned b1d170b archives. The iOS PDF lists Device ID, Product Interaction and Other Diagnostic Data, each NO tracking / NO linked, Analytics + App Functionality, attributed to GoogleCast.framework. TV lists no collected data. This agrees with the independently combined manifests in `privacy-aggregate.json`.

Both PDFs also report an error: the app-owned manifest is missing `NSPrivacyCollectedDataTypes`. Syntax validation alone did not catch this. Source manifests now explicitly declare an empty array for app-owned collection. Vendor manifests are unchanged. Fresh archives and regenerated PDFs are required to verify the correction; the old archives/PDFs remain evidence of the failure. Full archived-file and PDF hashes are preserved in `preserved-archive-and-report-hashes.json`; original executable hashes still match inspection.json. No app signing/export occurred.


### Corrected report verification completed

The b33c4d1 unsigned archives were opened in Xcode Organizer and Generate Privacy Report saved both PDFs under `artifacts/release-b33c4d1/`. PDFKit parses each as one page. The iOS report retains exactly the same three GoogleCast categories, purposes and NO linked / NO tracking flags, with no Errors Encountered section. TV's 805-byte report is a valid blank page with no text/errors, consistent with its six archived manifests declaring no collected data. This is report reconciliation, not runtime traffic measurement or final App Store label approval.

`privacy-report-verification.json` records PDF sizes/hashes and the archived source revision. Both corrected executable hashes still match inspection.json. All 486 preserved original archive/report files remain unchanged. The missing-key packaging defect is verified resolved. No signing, app export, validation, upload or credentials were involved; the GUI lane has been released.
