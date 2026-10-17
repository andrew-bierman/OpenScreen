# Filter data and converter notices

The EasyList authors (https://easylist.to/) provide EasyList and EasyPrivacy.
OpenScreen distributes the checked-in list snapshots and derived `Apps/iOS/Resources/blocker.json`
under **Creative Commons Attribution-ShareAlike 3.0 Unported, or any later version**.
The list authors offer a dual-license choice; OpenScreen selects the CC BY-SA option.
See `CC-BY-SA-3.0.txt` and https://easylist.to/pages/licence.html (checked 2026-10-17).
Upstream sources and exact snapshot identifiers/hashes are recorded in
`Apps/iOS/Resources/filter-manifest.json`.

Changes: the two upstream snapshots are combined and transformed by Brave's Safari
content-blocking converter; unsupported rules are omitted and counted. Generated
JSON is an adaptation of the lists and retains their attribution and share-alike
terms. These terms apply to the filter data, independently of the app source license.
Commercial distribution remains permitted subject to the license obligations.
The source snapshots remain available in `Tools/filters/inputs/` for reproduction.
Do not assume these licenses cover other filter subscriptions.

Brave Software and adblock-rust contributors provide adblock-rust 0.13.3,
https://github.com/brave/adblock-rust, pinned to commit
6028a6d5735f1e81346eeef73c194c7240035248, under Mozilla Public License 2.0.
See `MPL-2.0.txt`. No upstream files are modified. The build tool invokes its public
Rust library; the shipped iOS app bundles generated declarative data, not the Rust
library. Preserve MPL source availability/notices if distributing the compiler or
modified MPL-covered files. Dependency versions and checksums are in Cargo.lock;
check their license obligations before redistributing tool binaries.
