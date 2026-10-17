# Replace custom browser/protection work with maintained components

User priority: library reuse before extending custom browser code.

1. Evaluate Mozilla BrowserKit WebEngine/TabDataStore external consumption and DuckDuckGo ContentScopeScripts integration in an isolated branch. Pin exact revisions; inventory selected target licenses, transitive dependencies, native message bridges and network defaults.
2. Run current dynamic/cross-origin/signed-URL, cached Back/failed-load, private-store, production-block/off/on and actual-player fixtures through candidates. Add missing upstream-supported protection cases before comparing.
3. Adopt the component that removes custom behavior while preserving native SwiftUI UX, public iOS APIs, privacy and player compatibility. Remove replaced code. Record measured integration cost and any rejected candidate's specific limitation.
4. Evaluate AdGuard's advanced path only if a concrete protection gap justifies it and its runtime/distribution obligations are resolved. Never call native WebKit JSON full advanced-rule support.

Acceptance: at least one candidate compiles and runs or has a concrete reproducible blocker; adoption/rejection is based on behavior rather than stars. No universal browser or casting parity claim from package availability. Track any required source-reuse notices and asset exclusions.

Reference: [upstream assessment](../../Research/library-reuse.md). Local issue brief; not externally filed.


Implemented adoption: generated pinned DuckDuckGo elementHiding with maintained settings/exceptions, Apache/ISC/MIT notices, production resources and per-site recovery. Actual browser test proves collapse, video preservation, delayed restoration and off/on behavior. Existing real video/filter tests remain green. Mozilla remote package does not expose its nested WebEngine target; details and reproducible proof are in Research/browser-library-spike.md. Official uBO core is separately adopted for offline reference tests, not iOS enforcement.
