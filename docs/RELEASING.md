# OpenScreen release and TestFlight handoff

## Candidate

Use a clean checkout of the approved version tag (`vX.Y.Z`), never of `main`: a merge to `main` tags the next version, and only the tag holds the number. Record its SHA, Xcode version, build numbers and OS versions with each receipt. [Project configuration](../project.yml) reads 0.0.0 (1) for both apps on `main` and leaves the development team empty.

| Scheme | Destination | Bundle identifier |
| --- | --- | --- |
| OpenScreen | iPhone and iPad | `com.biermancollective.openscreen.app` |
| OpenScreenTV | Apple TV | `com.biermancollective.openscreen.app` |

On 2026-12-15 the configured App Store Connect API account returned HTTP 200 with zero visible apps for each of these IDs and for both legacy IDs. The identifier endpoint returned HTTP 403 for all four. This establishes neither availability nor permission to create records. October signing and archive receipts refer to earlier builds.

## Before signing

1. In Certificates, Identifiers & Profiles → Identifiers, Andrew or the account owner checks both exact IDs under Bierman Collective LLC. In App Store Connect → Apps, check all statuses and match by identifier. Reuse existing records. Obtain approval for each missing registration and separate record, SKU, name, territories and signing route before creating anything. Stop if new credentials or access changes are required.
2. Run `python3 scripts/generate-project.py` and `swift test -j 3`. In Actions → Native validation → Run workflow, select the version tag (`gh workflow run ci.yml --ref vX.Y.Z`). Record the SHA and verify both Apple suites actually ran. Download native-test-evidence. A green run for another revision cannot qualify this one.
3. Follow the [qualification policy](release/APPROVAL-AND-HARDWARE.md) (automated simulator/E2E tests or shipping blind; no manual physical iPad + Apple TV LAN hardware QA pass is required).
4. In Xcode select each scheme and its generic device destination, then Product → Archive. Use only the approved team and signing configuration. Inspect the identifiers, version and unique build numbers in Organizer. Generate each privacy report if needed and retain archives/reports privately.
5. Privacy ("Data Not Collected" / all Nos — no user data stored or sold), export-compliance, and canonical Support ([https://github.com/andrew-bierman/OpenScreen/issues](https://github.com/andrew-bierman/OpenScreen/issues)) / Privacy Policy ([https://biermancollective.com/privacy-policy](https://biermancollective.com/privacy-policy)) URLs are cleared. Only confirming Universal Bundle ID `com.biermancollective.openscreen.app` (single ASC listing `6849687990` for both `IOS 1.0` and `TV_OS 1.0`) and completing the ASC submission questionnaires remain on Andrew.

## Authorized distribution only

In Organizer → Archives select each matching archive → Validate App. Resolve every validation error. Record the pair of validation receipts. After explicit upload approval, use Distribute App → App Store Connect → Upload for each archive. Confirm processing and complete any outstanding ASC submission questionnaires for both builds.

In each app’s TestFlight tab, select the approved tester group and add the matching build (or submit directly to App Store review without a manual hardware QA gate). Supply test notes, sample URLs and companion installation steps if needed for App Review. Obtain separate authorization for external invitations, Beta App Review and App Store submission.
