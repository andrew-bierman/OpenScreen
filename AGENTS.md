# OpenScreen verification

- Generate with `python3 scripts/generate-project.py` to restore the reviewed package pins after XcodeGen.
- Use disposable simulators and an explicit UDID. Read the installed bundle ID from the built Info.plist. The October qualification notes use older identifiers.
- Run the portable checks in `.github/workflows/ci.yml`. For private repositories, a skipped Apple job gives no evidence about the candidate. Record the tested revision and both suite results.
- Keep raw captures, signing material and test bundles out of Git. Follow [the release gates](docs/RELEASING.md) before device or store work.
- **Native SwiftUI**: Build screens with `NavigationStack`, `.toolbar`, `Menu`, `.sheet` and `Form`/`Section`. Do not add custom replacements for them, or sticky or pinned custom headers outside a `ScrollView`/`List`. Show side panels with `adaptivePanel`, not `inspector`, which crashes on rotation ([details](Apps/iOS/AdaptivePanel.swift)). Full-screen tvOS playback needs no navigation chrome.
