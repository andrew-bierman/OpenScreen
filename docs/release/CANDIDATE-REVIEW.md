# OpenScreen integration review · 2026-12-15

## Discovery and trust persistence (opsc-5yc)

Compared `b56eaa5` with `6a441ff2` on the former discovery-warning branch. The candidate bounds discovery limitation messages, excludes query/fragment filename hints, adds navigation and HTTP recovery coverage, and includes a simulator-only synthetic trust-persistence host plus receiver trust changes. All seven jobs passed in [November 16 Native validation](https://github.com/andrew-bierman/OpenScreen/actions/runs/43781541568).

The ten changed files have identical content at `aa951ef`, the merge of [#2](https://github.com/andrew-bierman/OpenScreen/pull/2). The remaining seven files between candidate and merge are the coordinated playback workflow, script, phone and TV UI changes and tests from [#1](https://github.com/andrew-bierman/OpenScreen/pull/1). No discovery hunks are missing. The discovery script and its regression suite still match at `38ba8a9`. No candidate reconstruction is needed.

## Receiver registration (opsc-64q0)

[Original hosted failure](https://github.com/andrew-bierman/OpenScreen/actions/runs/40228906501/job/121276206823) · native-test-evidence 12611868402. The downloaded ZIP passed integrity verification and matched GitHub’s SHA-256 `97876727e57e0548f3dacbb0493ce88676aeb23d6e4c21a90b48120b6827b003`.

[PR #3’s hosted run](https://github.com/andrew-bierman/OpenScreen/actions/runs/47773409928) passed both Apple suites on `a5b1ec49` after explicitly installing the receiver before XCTest. [#5](https://github.com/andrew-bierman/OpenScreen/pull/5) changed the receiver ID. Verify registration against the built Info.plist on every run. The [December main run](https://github.com/andrew-bierman/OpenScreen/actions/runs/49138368736) skipped Apple and failed before any Linux job steps due to billing. Repeat Native validation on the landed revision before claiming hosted coverage.
