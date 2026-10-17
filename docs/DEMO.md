# Reproducible demo and screenshots

1. Generate the project with `python3 scripts/generate-project.py`.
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


## Native Multiview demo

Run the fixture server with `--lan` for physical devices; use the machine's LAN address rather than phone/TV loopback. On simulators, open `http://127.0.0.1:8765/multiview` to discover four distinct owned live streams. Pair the phone with OpenScreenTV, play the first source, then Continue browsing and add the next detected sources to Multiview using the retained connection. TV controls reopen from the browser's bottom button.

Use Listen to select one audio track, Fullscreen/Return to grid to change layout, and Retry/Remove for individual failures. Exit restores the queue player; a queue-backed tile explicitly removed from Multiview remains available for Retry/Next. Closing a private browser session clears the phone's private connection/status; direct TV playback continues until stopped or pairing is revoked.

Run the OpenScreenTV scheme's TVUITests for the automated four-live-stream demonstration. Its screenshot attachment is named `Four live Multiview tiles`; it contains no pairing code. The test reads the code before casting and never prints it. Simulator decoder success does not establish hardware capacity, sustained live performance or physical Siri Remote accessibility.

Reproduce selected upstream cleanup resources with `python3 Tools/browser-protection/prepare.py --check`. Run the separate official uBO reference with `npm ci --ignore-scripts --prefix Tools/ubo-evaluation` followed by `npm test --prefix Tools/ubo-evaluation`.
