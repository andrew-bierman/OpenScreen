# OpenScreen release and TestFlight handoff

## Candidate

Use a clean checkout of the approved main commit. Record its SHA, Xcode version, build numbers and OS versions with each receipt. [Project configuration](../project.yml) defines 1.0.0 (1) for both apps and leaves the development team empty.

| Scheme | Destination | Bundle identifier |
| --- | --- | --- |
| OpenScreen | iPhone and iPad | `com.biermancollective.openscreen.app` |
| OpenScreenTV | Apple TV | `com.biermancollective.openscreen.app` |

On 2026-12-15 the configured App Store Connect API account returned HTTP 200 with zero visible apps for each of these IDs and for both legacy IDs. The identifier endpoint returned HTTP 403 for all four. This establishes neither availability nor permission to create records. October signing and archive receipts refer to earlier builds.

## Before signing

1. In Certificates, Identifiers & Profiles → Identifiers, Andrew or the account owner checks both exact IDs under Bierman Collective LLC. In App Store Connect → Apps, check all statuses and match by identifier. Reuse existing records. Obtain approval for each missing registration and separate record, SKU, name, territories and signing route before creating anything. Stop if new credentials or access changes are required.
2. Run `python3 scripts/generate-project.py` and `swift test -j 3`. In Actions → Native validation → Run workflow, select main after hosted capacity is restored. Record the SHA and verify both Apple suites actually ran. Download native-test-evidence. A green run for another revision cannot qualify this one.
3. Follow the [physical pass](release/APPROVAL-AND-HARDWARE.md) and [reviewer checks](REVIEWER.md). Confirm each advertised route, permission prompt and recovery path. Record limitations and retake the approved fixture-only screenshots from the qualified build.
4. In Xcode select each scheme and its generic device destination, then Product → Archive. Use only the approved team and signing configuration. Inspect the identifiers, version and unique build numbers in Organizer. Generate each privacy report and reconcile SDK behavior, notices and collection with the [privacy inventory](PRIVACY-RECONCILIATION.md). Retain the archives and reports privately.
5. Andrew confirms the [listing copy](STORE-MATERIALS-DRAFT.md), seller, support contacts, privacy answers, export questionnaire and age rating separately for each app. Check unrestricted web access on the browser. Verify public support and privacy links and reviewer sample access from a clean network.

## Authorized distribution only

In Organizer → Archives select each matching archive → Validate App. Resolve every validation error. Record the pair of validation receipts. After explicit upload approval, use Distribute App → App Store Connect → Upload for each archive. Confirm processing and complete any outstanding compliance questions for both builds.

In each app’s TestFlight tab, select the approved tester group and add the matching build. Supply test notes, sample URLs and companion installation steps. Confirm the tester can install both builds and complete on-TV approval. Obtain separate authorization for external invitations, Beta App Review and App Store submission.
