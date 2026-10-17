# uBO build-time evaluation

This isolated Node harness evaluates the **real upstream static network engine**;
it is not bundled with the iOS/tvOS apps and does not intercept WKWebView requests.
No upstream source is copied into the repository. npm downloads stay in ignored
folders. The package is GPL-3.0-or-later; inspect its installed LICENSE.txt before
redistribution. Original harness code follows the repository MIT license.

From this directory, with Node >=18 and npm installed:

```sh
npm ci --ignore-scripts --cache .cache
npm test
```

`package-lock.json` pins @gorhill/ubo-core **0.1.30**, registry integrity
`sha512-0QtDqjP7r7bQbiLO67ojEYkoaOyWeYy6heCOfkpygUfpYf/+iRfgM+ceCXSOsPXpNLgZg3aKqlD4LTxBw6WjNw==`.
Its npm publication identifies upstream revision
`daa62c30812a258c18524ba5d3821958973a338a`.

Three sequential subtests verify empty baseline, resource-type/exception
semantics, and matching against the same checked-in EasyList/EasyPrivacy used by
the production Brave compiler. The parent is also counted by Node: four passing
test records, **three independent behavior groups**. Matching is offline; no
requests are sent to those fixture URLs. This is not an HTTP or WebKit test.

Observed on 2026-10-17: Node v26.0.0, all three groups passed, zero skipped.
No claim of a broad differential comparison, filter effectiveness score, actual
page execution or full uBO compatibility is made by this small evaluation.
