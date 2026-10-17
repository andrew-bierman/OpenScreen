# uBlock Origin reuse assessment

Assessed 2026-10-17. Decision: use the upstream engine as an **isolated build-time
reference**, retain Brave's maintained WebKit-rule compiler for production today.
Do not market this browser as running full uBlock Origin.

## What is actually reusable

The official [@gorhill/ubo-core package README](https://github.com/gorhill/uBlock/blob/daa62c30812a258c18524ba5d3821958973a338a/platform/npm/README.md)
describes a dependency-free JavaScript static network filtering engine, a
singleton API and an early API subject to change. It exports
`StaticNetFilteringEngine`; `create`, `useLists`, `matchRequest`, `serialize` and
`deserialize` are documented. The pinned [package manifest](https://github.com/gorhill/uBlock/blob/daa62c30812a258c18524ba5d3821958973a338a/platform/npm/package.json)
is version **0.1.30**, Node >=18, ES modules, GPL-3.0-or-later. npm integrity is
locked in `Tools/ubo-evaluation/package-lock.json`; npm reports the same upstream
revision `daa62c30812a258c18524ba5d3821958973a338a`.

This is a genuine library, not a third-party port. It can validate static rule
matching offline. Its distributed entry point imports Node `fs`, `path`, `url`,
`module` and `util` APIs, so it cannot simply be injected into WKWebView. A port
would still need request enforcement and would not recreate the extension's UI,
cosmetic/scriptlet execution, response filtering or browser integration.

## The iOS constraint remains

Apple's public [WKContentRuleListStore](https://developer.apple.com/documentation/webkit/wkcontentruleliststore)
compiles declarative content rules for WebKit enforcement. A JavaScript matching
engine cannot create unrestricted synchronous interception of every HTTP(S)
subresource. Apple's [custom-scheme registration API](https://developer.apple.com/documentation/webkit/wkwebviewconfiguration/seturlschemehandler(_:forurlscheme:))
explicitly rejects schemes WebKit handles, including HTTPS. Replacing normal
page URLs with custom schemes is not an equivalent browser implementation.

Therefore the engine's ability to parse a filter does **not** prove WebKit can
enforce it. Existing Brave conversion statistics and actual WKWebView
block/player/recovery tests remain necessary. Neither desktop uBO nor uBO Lite
is an embeddable WKWebView extension.

## Code and data licenses are separate

- Engine code: upstream package declares **GPL-3.0-or-later**. The MIT app has not
  linked or bundled it. Running an independent development tool is a narrower
  adoption than shipping it inside the app; no app license change is asserted.
- uAssets data: its [filter header](https://github.com/uBlockOrigin/uAssets/blob/master/filters/filters.txt)
  links to the [uAssets GPLv3 license](https://github.com/uBlockOrigin/uAssets/blob/master/LICENSE).
  Those lists are not automatically covered by the engine package or existing
  EasyList notices. Scriptlets/resources also need their own inventory.
- Current bundled EasyList/EasyPrivacy remain under the project's existing
  separate filter-data notices. This evaluation only reads those checked-in
  lists; it downloads no uAssets lists.

GPL permits commercial use; optional paid features are not inherently the
problem. Distribution obligations, platform terms and compatible application
licensing need an explicit review before runtime bundling or adding uAssets
outputs. This assessment is not a legal conclusion about App Store eligibility.

## Verified proof and limits

`Tools/ubo-evaluation` contains an original tiny reproducible Node test harness.
`npm ci --ignore-scripts --cache .cache && npm test` passed on Node v26.0.0:

| Behavior group | Observed |
| --- | --- |
| Empty-engine baseline | Owned fixture ad route allowed |
| Original synthetic rules | Script blocked, image allowed, exception overrides block |
| Checked-in production EasyList/EasyPrivacy | `/vendor/doubleclick.min.js` blocked; MP4, HLS and ordinary player script allowed |

Three independent groups pass (Node reports four records including their parent).
The matches use owned local fixture URL shapes and send **no network requests**.
This validates actual uBO matching, not HTTP delivery, WebKit enforcement,
comprehensive list parity or browser player compatibility. Existing native
WebKit tests cover a subset of those separate concerns.

## Adoption sequence

1. Keep this pinned offline reference available to developers. No runtime SDK,
   backend, proprietary credentials or app dependency is introduced.
2. Expand the corpus with original popup, third-party/domain and player
   compatibility cases. Compare uBO decisions, Brave decisions and actual
   WKWebView behavior; classify deliberate conversion limitations separately
   from defects. Do not implement a homegrown substitute matching engine.
3. Consider selected uAssets only after pinning revision, per-file notices,
   accepted conversion coverage and real player breakage tests. No wholesale
   list import or silent removal of unsupported rules.
4. Prefer a maintained, license-compatible WebKit integration for scriptlet or
   cosmetic gaps where justified. Full desktop-uBO equivalence remains
   unimplemented and must not be claimed.
