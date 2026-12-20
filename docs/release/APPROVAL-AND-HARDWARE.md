# Concrete release decisions and qualification policy

## Account and listing decisions

Use the [current release checklist](../RELEASING.md) for the scoped December 15 API results. The previous Developer portal search covered only the old namespace. Do not use that search to infer whether either current identifier is available.

Andrew needs to confirm the owning team, Universal Bundle ID `com.biermancollective.openscreen.app` (single ASC listing `6849687990` for both `IOS 1.0` and `TV_OS 1.0`), final names, seller and signing scope, and complete the ASC submission questionnaires. Proposed SKUs are `openscreen-ios` and `openscreen-tvos`, subject to availability. Check for existing registrations and records before proposing new ones. Keep credential changes, uploads and submissions separate.

Canonical Bierman Collective URLs apply to both platforms on that listing: Support URL is [https://github.com/andrew-bierman/OpenScreen/issues](https://github.com/andrew-bierman/OpenScreen/issues) and Privacy Policy URL is [https://biermancollective.com/privacy-policy](https://biermancollective.com/privacy-policy). Privacy ("Data Not Collected" / all Nos), export-compliance, and support/privacy URL sign-off are cleared. The app-specific [support](support.md) and [privacy](privacy.md) texts remain historical drafts.

## Automated qualification policy (no manual hardware QA gate)

Manual Andrew-as-QA physical iPad + Apple TV LAN hardware passes are no longer a release gate. Qualification relies on automated simulator, `swift test`, and UI/E2E test suites in CI, or shipping blind for physical-LAN behaviors that simulators cannot exercise.

If a developer optionally runs a local LAN check for debugging, keep it non-blocking: use owned fixtures from the portable package, avoid private URLs or pairing secrets in logs, and do not gate TestFlight or App Store submission on manual hardware sign-off.
