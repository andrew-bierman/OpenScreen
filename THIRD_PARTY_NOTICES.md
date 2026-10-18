# Third-party components and data

Original app code, synthetic test media and vector assets use the MIT license in `LICENSE`. The following have their own terms; no repository license overrides them.

| Component | Use | License / obligations |
|---|---|---|
| Apple SwiftUI/WebKit/AVFoundation/Network | System frameworks, public APIs | Apple SDK/distribution agreements apply; not vendored open-source app code. |
| Brave adblock-rust 0.13.3, pinned full revision | Build-time Safari filter conversion only | MPL-2.0; notices and exact source revision in `Licenses/filters/`. Publish modifications to covered files if distributed. No Rust runtime linked into the app. |
| EasyList / EasyPrivacy snapshots and derived JSON | Bundled blocking data | Chosen CC BY-SA 3.0-or-later option, attribution/source hashes/license in `Licenses/filters/`; derived data retains its share-alike terms. |
| Rust converter transitive dependencies | Development tool only | Cargo.lock fixes versions; inspect crate licenses before distributing a built converter. Source-only tooling is not an app runtime dependency. |
| DuckDuckGo Content Scope Scripts + privacy configuration | Selected elementHiding code and maintained data | Apache-2.0; pinned generator/manifest and complete notices in `Licenses/browser-protection/`. No fonts, logos or other app assets copied. |
| immutable-json-patch / urlpattern-polyfill | Transitive code in generated elementHiding bundle | ISC / MIT respectively; full texts included with the DuckDuckGo notices. |
| Official @gorhill/ubo-core 0.1.30 | Isolated development reference tests only | GPL-3.0-or-later. Installed through its pinned package lock; not linked, copied into or shipped with the app. No uAssets data imported. |
| Apple Swift Certificates 1.21.0 / Swift ASN.1 1.7.3 | Native pairing certificate construction / DER serialization | Apache-2.0; preserve upstream LICENSE and NOTICE files and applicable bundled-source notices. Unmodified license/notice texts are in `Licenses/pairing/`; reviewed revisions and component distinctions are in Research/pairing-library-assessment.md. |
| Apple Swift Crypto 4.5.2 | X509 transitive cryptographic support | Apache-2.0 top-level, with upstream NOTICE and bundled-source attribution. Exact supported release includes the Xcode 26 module-anchor fix; no package source is patched. |
| XcodeGen | Project generation, developer-installed | MIT, not linked into app. |
| imageio-ffmpeg / FFmpeg | Optional development fixture generator | Python wrapper BSD-2-Clause; its binary has FFmpeg build-specific LGPL/GPL terms. Neither executable is committed or bundled in the app. Synthetic output is original media. |

See [filter attribution and licenses](Licenses/filters/README.md), [source manifest](Apps/iOS/Resources/filter-manifest.json) and [reproducible tool](Tools/filters/README.md).

GoogleCastDynamic 4.8.6 and GTMSessionFetcher 3.5.0 are now linked on iOS. See Research/cast-sdk.md and the reviewed package resolution; the SDK binary is governed by Google Cast terms, distinct from the Apache-2.0 wrapper. No Roku, Matter, Media3 or Samsung SDK is currently linked. Their licenses, SDK terms, receiver distribution and device capabilities must be audited at each integration milestone. Google Cast's SDK terms are distinct from licenses on documentation samples. A future optional IAP does not remove any open-source or data license obligation.

This record is an engineering inventory, not a completed App Store/legal clearance. The shipping configuration and notices require release review.
