# Initial audit

The implementation received independent review across nine lenses: correctness, SwiftUI/API use, architecture, security/privacy, performance, test quality, license/dependency risk, simplification and requirements coverage. Fresh validation confirmed two P2 findings and no P0/P1 findings. Follow-up review inspected the fixes. This is source review, not a security certification.

- Navigation changed discovery identity before a new document committed. Failed provisional navigation could leave the visible page unable to report media. Regression tests cover surviving-document discovery and cached Back navigation. The fix keeps accepted identity until commit and reconciles restored documents without installing duplicate observers.
- The tvOS target allowed local networking but omitted the user-selected-media ATS exception already present on iOS. The generated tvOS bundle now includes it; a regression inspects the actual built bundle. A public-host HTTP playback run remains part of hardware qualification.

The external Claude review route returned HTTP401 for invalid OAuth credentials. Native independent reviewers supplied the fallback; no cross-model success is claimed. Five simplification reviewers also ran, with seven small cleanups applied and behavior checks retained.

## Open verification gaps

Follow-up tests closed the simulator gaps for actual host expiry/rotation, malformed live transport frames and immediate tvOS media failure/recovery. See [issue 11](issues/11-adversarial-integration.md) for sender-model callback/retry/cancel integration, post-readiness stream failures, stalled authenticated peers and public HTTP hardware qualification. Existing tests do not prove those remaining boundaries.

Physical phone-to-TV discovery, AirPlay, receiver playback, reconnection and background endurance remain release gates. Broader receiver families, subtitles and quality/live controls remain roadmap work. No full-parity claim is supported.

## Browser-test route assessment

The product is a native app with embedded WebKit, without a web application frontend. The browser-testing skill's desktop-web route is skipped for that reason. Native WebKit integration and XCUITest exercise the actual browser, media-selection and playback flows. Physical receiver routes are skipped because no physical iPhone is connected. Fixture pages are test inputs, not a substitute desktop implementation of the product.

Review reports and xcresult bundles are local build evidence; they contain machine paths and are excluded from source. Verification outcomes and remaining gaps are recorded in [VERIFICATION.md](VERIFICATION.md).


## Multiview and library follow-up

A targeted independent pass identified two P2 lifecycle defects: the queue did not resume after a primary stream ended during Multiview, and private sender cleanup depended on a dismissed sheet binding. Both were fixed; regression evidence is in VERIFICATION.md. A subsequent full nine-lens review against this milestone returned no actionable findings. The external Claude route remained unavailable; it was not retried.

Five simplification lenses found two indentation cleanups, applied to the native sender views. Proof tests were preserved. Receiver Form sections were also separated to avoid nested grouping. The follow-up adds no claim of hardware capacity or full receiver-family parity. Remaining edge-case coverage is retained in issues 11 and 13.
