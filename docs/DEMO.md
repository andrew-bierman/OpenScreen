# Reproducible demo and screenshots

1. Generate the project with `xcodegen generate`.
2. Start owned local media: `python3 scripts/serve-fixtures.py`.
3. Run `OpenScreen` on an iPhone simulator with launch arguments `--fixture-url http://127.0.0.1:8765/dynamic` (DEBUG only).
4. Open Detected Media, choose Play, then This device or AirPlay. Inspect playback and queue controls. Device/simulator route availability differs.
5. Run the scheme's UI tests for automatic screenshot attachments of protected browsing, private mode and native playback. Keep `.xcresult` artifacts locally; do not commit private browsing screenshots.
6. Repeat on iPad in portrait/landscape and large Dynamic Type. Use Xcode's accessibility inspector and physical VoiceOver before qualification.

With XcodeBuildMCP, first discover current tools/help. Pass all project/scheme/device arguments and a repository-local DerivedData path explicitly; inherited defaults may belong to another project. Example (replace simulator UUID):

```sh
xcodebuildmcp simulator build-and-run --project-path "$PWD/OpenScreen.xcodeproj" --scheme OpenScreen --simulator-id YOUR_UUID --derived-data-path "$PWD/DerivedData" --launch-args --fixture-url http://127.0.0.1:8765/dynamic
xcodebuildmcp simulator screenshot --simulator-id YOUR_UUID --return-format path
```

The CLI writes screenshot/log artifacts to its configured workspace. Copy only public-fixture screenshots into your chosen ignored `artifacts/` directory. Original vector mark is `Assets/mark.svg`; edit the SVG directly for reproducible flat artwork.

Native TV demo: run `OpenScreenTV` separately, discover it through the receiver destination, enter the displayed ephemeral secret and explicitly play the selected source. A physical TV cannot fetch `127.0.0.1` from the Mac: opt into `serve-fixtures.py --lan` on a trusted network and browse the Mac LAN address. Do not expose the fixture service to the internet. Never record pairing secrets in published demos.

Hardware evidence needs model/OS, app revision, route used, source fixture, observed output, queue/seek/failure results and phone background duration. Simulator screenshots alone cannot establish that evidence.
