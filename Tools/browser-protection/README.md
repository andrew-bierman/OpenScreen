# Browser library adoption probe

This isolated probe imports unmodified DuckDuckGo `elementHiding` through its own Apple bundler and verifies behavior in WKWebView. OpenScreen now bundles this selected feature and its maintained configuration; the isolated probe remains useful for upstream upgrades.

Run from the repository root, with CrucialX10 mounted:

```sh
python3 Tools/browser-protection/prepare.py --check
xcodegen generate --spec Tools/browser-protection/NativeProbe/project.yml
xcodebuildmcp simulator test --project-path "$PWD/Tools/browser-protection/NativeProbe/BrowserLibraryProbe.xcodeproj" --scheme BrowserLibraryProbe --simulator-id <available-iPhone-simulator-ID> --derived-data-path "$PWD/Tools/browser-protection/.cache/DerivedData" --extra-args CODE_SIGNING_ALLOWED=NO -parallel-testing-enabled NO
```

Read the installed `xcodebuildmcp-cli` skill before native commands and choose an available simulator ID. Requires Node/npm, Xcode, XcodeGen, XcodeBuildMCP and Python3. All downloads/npm cache/build outputs stay under this directory's ignored `.upstream`/`.cache`. `npm ci --ignore-scripts` uses upstream lockfile; esbuild's platform binary comes from its locked optional package.

The exact native configuration and per-site allowlist replacement are in `NativeProbe/Tests/ProtectionTests.swift`. Configure WKUserScript at document start in the page world; apply per-site controls before each navigation. The deliberately small local config is a test fixture, not a maintained production rule list. The isolated suite tests safe empty-container collapse, late video restoration and per-site disable; it does not demonstrate actual decoding/casting, effectiveness across real sites or iWebTV parity.

Generated code contains DuckDuckGo Apache2, immutable-json-patch ISC and urlpattern-polyfill MIT code. `prepare.py` collects their full license texts beside the artifact. No DuckDuckGo font/assets, app telemetry features or remote privacy-config/tracker database are included. The selected implementation attempts a local `addDebugFlag` WebKit message when hiding; its code catches a missing handler. Do not wire that to analytics.

See `Research/browser-library-spike.md` for the comparative adoption decision.
