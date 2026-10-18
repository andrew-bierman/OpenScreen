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


## Official Cast sender follow-up

A full independent seven-persona review of the bounded Cast sender diff against 6dcc339 returned zero actionable findings. It inspected the final explicit framework link settings. Root subsequently verified 36 iOS tests and the unsigned arm64 build; reviewers did not run those checks. The receipt remains local at `/tmp/compound-engineering-501/ce-code-review/googlecast-20261018`. The external review provider remained unavailable, so native independent adversarial review supplied that lens.

Five simplification lenses (reuse, quality, efficiency, tests, comments) were applied inline to this small SDK adapter scope. No behavior changes were warranted; proof tests were preserved. The main-thread Objective-C protocol explanation remains because its SDK constraint is not encoded by imported isolation annotations. No separate lint configuration exists; Swift 6 compiler checks, full native tests and diff whitespace checks pass. Connected SDK lifecycle/queue behavior and private restoration remain evidence gaps rather than a claim of parity.


## Physical presentation follow-up

Independent inspection found no layer-sharing defect. Physical measurement did establish inadequate video height, addressed by dedicated grid space and consolidated native menus. The direct Xcode Devices capture establishes four visible fixture images; AVPlayer status/readiness alone was not used for that conclusion.

An independent review identified one P2 test gap: a steady-playback loop could repeatedly inspect cached status. The final test requires connection, newer status revisions, exactly four tiles and Playing in each interval. Review of the fixture correction found no additional actionable bugs. Native-menu navigation failures were diagnosed using captured focus geometry and menu cells; final assertions validate receiver audio/expansion state after real remote input.

Five inline simplification lenses retained the bounded native view changes and proof assertions; no further behavior changes were warranted. Tests and this evidence already carry the non-obvious HLS/capture reasoning, so a separate learning document was unnecessary. Full iOS regression and physical TV UI results are in VERIFICATION.md; no hosted CI or whole-project parity claim is made.

Final independent review of the reconnect assertions and native-menu test returned no actionable defects. The paused-state/queue identity/position checks and subsequent time advancement passed against the physical receiver. No new tests were weakened to obtain these outcomes.
