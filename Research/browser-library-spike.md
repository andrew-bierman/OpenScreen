# Browser library adoption comparison

2026-10-17. Isolated probe only; production adoption and its regression results must be recorded separately. Original project/browser code was not replaced by this probe.

## Recommendation

Adopt a **narrow, pinned DuckDuckGo ContentScopeScripts `elementHiding` build**, accompanied by the matching maintained element-hiding configuration, as an optional complement to the existing Brave/WebKit network rules. It supplies established empty-ad-container detection, media-aware preservation, late-content restoration, domain exceptions and site overrides. Keep native WKUIDelegate/navigation policy for popup handling: this library has no general popup-blocking/window.open feature. Do not adopt Mozilla's entire WebEngine just to replace a small WKWebView adapter until a maintained external-consumer package is available.

This recommendation is based on generated upstream code and actual WKWebView tests, rather than successful package import. It does not establish real-site blocking effectiveness, video decoding/casting compatibility or feature parity.

## Pins and concrete feasibility

| Candidate | Pinned source | Result |
|---|---|---|
| Mozilla Firefox BrowserKit WebEngine | [`0bd83b3b97a7dd97b23914030bd2292710b9fb5e`](https://github.com/mozilla-mobile/firefox-ios/tree/0bd83b3b97a7dd97b23914030bd2292710b9fb5e/BrowserKit) | Root SwiftPM manifest is development Danger tooling, exporting only `DangerDepsFirefox`; `swift package dump-package` confirms there is no root `WebEngine` product. WebEngine is in the nested BrowserKit manifest, which cannot be selected by a remote SwiftPM subdirectory argument. That package depends on Common/GCDWebServers; Common pulls Dip, SwiftyBeaver and Sentry-Dynamic. WebEngine and Common declare unsafe build flags. No full Firefox clone, iOS compile or runtime adoption was attempted after this concrete packaging mismatch. |
| DuckDuckGo ContentScopeScripts | [`94ec06d082bd42c07b1b06649fc420d9bc98c0ea`](https://github.com/duckduckgo/content-scope-scripts/tree/94ec06d082bd42c07b1b06649fc420d9bc98c0ea) | Public Swift package exports a resource bundle. Main and inspected released/17.29.0 revision `45b8592dcf846c90d8969b469c2b7acc86fc5689` omit the four declared generated JS resources. Unmodified package sources compile on macOS with four `Invalid Resource` warnings; import alone provides no protections. The upstream Apple bundler successfully builds an allowlisted `elementHiding` artifact after locked npm installation. Isolated iOS app/test target compiles and runs it. |
| Matching privacy configuration | [`2bfddfb3f2d7d7159539aa59046d2579ef829e8f`](https://github.com/duckduckgo/privacy-configuration/blob/2bfddfb3f2d7d7159539aa59046d2579ef829e8f/features/element-hiding.json) | Revision comes from ContentScopeScripts' npm lockfile. Supplies 124 global rules and 323 domain sets, plus upstream exceptions. Probe emits just this feature's settings/exceptions with explicit enabled state; no unrelated remote configuration, telemetry rules or assets. Runtime native tests below use a controlled small configuration; the complete maintained configuration still requires OpenScreen fixture validation. |

Mozilla's root [manifest](https://github.com/mozilla-mobile/firefox-ios/blob/0bd83b3b97a7dd97b23914030bd2292710b9fb5e/Package.swift) and nested [manifest](https://github.com/mozilla-mobile/firefox-ios/blob/0bd83b3b97a7dd97b23914030bd2292710b9fb5e/BrowserKit/Package.swift) make the packaging constraint reproducible. This is not evidence that Firefox's engine is bad or cannot be vendored; vendoring its monorepo dependency graph is a larger maintenance commitment than this feature requires. MPL-2.0 obligations apply to covered source modifications; other package dependencies need their own audit before distribution. No claim that Sentry initializes merely from a dependency declaration is made.

## Generated artifact and runtime tests

`python3 Tools/browser-protection/prepare.py` downloads the pinned 23.9 MB source archive, verifies its SHA-256, installs the upstream npm lockfile with lifecycle scripts disabled, and calls the upstream `bundle` function with `featureNames: ['elementHiding']`. The generated tracker lookup is `{}` because this feature does not need it; unlike upstream `bundle-trackers`, this path never fetches a live tracker CDN database. Selected feature source is unmodified.

- Source archive SHA-256: `8f07de20ea2ad9140ce7f2a29c50f78a1dc216c8c9b1d761f0124bef6a83e785`.
- Upstream lockfile SHA-256: `31c97a58aa02ce16f8c6490f8f031d3c00468923999b278e18945df965bdf55f`.
- Final JS: 163,195 bytes, SHA-256 `f3f594fbb9fd0139e25495c52363a4c00f9c6874764aed94d0ff5db8f5ff41ab`.
- Toolchain: Node 26.0.0, npm 11.12.1, installed Xcode/Swift toolchain. Download/cache/DerivedData stay under the ignored spike directories on CrucialX10.
- Repeated generation produced the same final JS digest.

The isolated iOS simulator suite passed **2 tests, 0 failures, 0 skips** against the final artifact. Its contracts are: empty ad container collapses; a container already containing a video remains present; adding a video after collapse causes upstream timed compatibility checks to restore it; the per-site unprotected-domain configuration preserves the container. This is DOM/player-container evidence, not AVPlayer decoding or physical-device evidence. A SwiftUI host is used only to run WKWebView XCTest; no OpenScreen UI was changed.

Final local evidence bundle: `test_sim_2026-10-17T19-55-15-150Z_pid67341_0ae5eddb.xcresult` in the local XcodeBuildMCP result-bundles workspace. The earlier broader tracker-lookup bundle also passed 2 tests; it is superseded by the deterministic empty-lookup artifact above. No baseline OpenScreen tests were rerun by this isolated probe.

## Integration boundary

`Tools/browser-protection/NativeProbe/Tests/ProtectionTests.swift` demonstrates exact bootstrap. Load the generated JS as a document-start `WKUserScript` in the page content world. Replace `$CONTENT_SCOPE$`, `$USER_UNPROTECTED_DOMAINS$`, and `$USER_PREFERENCES$` with JSONSerialization output, never string interpolation of page URLs or HTML. Preferences identify platform ios, disable debug and supply a fresh session UUID. Apply native per-site protection settings before each document navigation, with the existing reload recovery control. Upstream elementHiding intentionally returns early inside frames; the top-level behavior does not imply iframe ad collapse.

For production, bundle only the generated JS and selected maintained settings as build artifacts with hashes/revision manifest. The native bridge should not register unrelated DDG app services. The selected feature attempts a local `addDebugFlag` WebKit message when hiding; absence of a handler is caught by upstream. No telemetry feature is built or enabled and no network telemetry bridge should be added. This is not a general audit of every possible ContentScopeScripts feature.

Before claiming adoption complete, run OpenScreen's actual blocking/player/discovery/private-mode/navigation regressions against the maintained configuration, including late player population and per-site recovery. Measure duplicate work with Brave cosmetic output; discard the addition if no useful incremental behavior survives compatibility tests. Do not replace the maintained settings with an expanding handcrafted selector list.

## Licensing and distribution

The emitted artifact includes:

- DuckDuckGo ContentScopeScripts: Apache-2.0, Copyright 2010-2021 Duck Duck Go, Inc.; preserve [LICENSE.md](https://github.com/duckduckgo/content-scope-scripts/blob/94ec06d082bd42c07b1b06649fc420d9bc98c0ea/LICENSE.md), relevant notices and identify integration/build modifications.
- immutable-json-patch 6.0.3: **ISC**, Copyright 2020-2026 Jos de Jong (verified from installed dependency LICENSE.md).
- urlpattern-polyfill 10.1.0: MIT, Copyright 2020 Intel Corporation (verified from installed dependency LICENSE).
- DuckDuckGo privacy-configuration selected data: Apache-2.0; its [license](https://github.com/duckduckgo/privacy-configuration/blob/2bfddfb3f2d7d7159539aa59046d2579ef829e8f/LICENSE) excludes DuckDuckGo logos/marks under separate terms. No logos/marks are copied.

`prepare.py` emits the four complete license texts beside the JS. Build-time npm development dependencies are not automatically runtime dependencies; inspect the generated bundle when changing the selected feature set. No upstream NOTICE file was found in this pinned ContentScopeScripts archive. Do not copy Duck Sans or unrelated app assets.
