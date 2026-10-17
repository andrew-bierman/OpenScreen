# Reproducible filter bundle

The app consumes one combined WebKit JSON bundle from maintained EasyList and
EasyPrivacy snapshots. Conversion uses Brave's native `content-blocking` API,
not an OpenScreen ABP implementation. Rust is a build-time dependency only.

With Rust 1.90.0 (rustup honors `rust-toolchain.toml`) and Python 3 available:

```sh
python3 Tools/filters/generate.py
python3 Tools/filters/generate.py --check
cargo test --locked --manifest-path Tools/filters/Cargo.toml
```

The default build uses the checked-in snapshots and verifies their hashes against
the existing manifest. `--check` also compares regenerated artifacts byte for byte.
Cargo.lock pins all dependencies and the Brave dependency uses a full Git revision.
The first Cargo build downloads those dependencies; it does not refresh list data.
Targets and generation temp files stay under `Tools/filters/target/`.

To deliberately update filter data:

```sh
python3 Tools/filters/generate.py --refresh
```

Review the input diff, license notices, version/commit headers, new hashes,
conversion failures and output changes together. The manifest has no wall-clock
build timestamp, so identical sources and toolchain reproduce identical bytes.
Upstream's unordered trigger arrays are sorted for deterministic JSON; rule array
ordering is preserved. Compilation ordering is delegated to Brave over the *combined* lists so exceptions
can affect both sources. Never split into independent WebKit lists without
preserving exception semantics. Unsupported rules, parser failures and badfilter
suppression are reported separately from converted source/output counts.

The converter cannot represent all ABP/uBO features. Unsupported scriptlets,
procedural cosmetics and advanced network directives do not execute in the app.
Some option subsets can lose unsupported resource types according to upstream;
counts inventory full failures, not proof of semantic equivalence. Cosmetic
selectors and regex validity must also pass the actual WKContentRuleListStore
compiler. This tool does not claim runtime WebKit validation or hardware tests.
Keep per-site disable/re-enable and load failure recovery visible in the app.

See `Licenses/filters/README.md` for data attribution, share-alike obligations and
the converter MPL notice. App source licensing does not relicense filter data.
