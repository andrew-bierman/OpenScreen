# OpenScreen

OpenScreen is a private, open-source browser for iPhone and iPad that finds video on any web page and lets you watch it on your device, over AirPlay, or on your Apple TV with the OpenScreen TV receiver.

Early build. Not on the App Store yet — build from source.

<img src="docs/app-store/screenshots/iphone-6-9/01-browser.png" width="300" alt="OpenScreen on iPhone">

## How it works

1. Open a site and start its video if needed.
2. Tap **Media: N** to see the sources OpenScreen found.
3. Pick a source and choose this device, AirPlay, or a nearby OpenScreen TV.
4. On the TV, tap **Allow** once. The pairing is remembered.

Tabs, private browsing, bookmarks, history and content filtering are built in. No backend, no analytics, no accounts. DRM, paywalls and blob:/MSE streams are not bypassed.

## Build

macOS with Xcode 26.5, Swift 6 and XcodeGen. iOS/tvOS 18+.

```sh
python3 scripts/generate-project.py
open OpenScreen.xcodeproj
```

Run `OpenScreen` (iPhone/iPad) or `OpenScreenTV` (Apple TV). For devices, set your own signing team locally.

## Try it with one device

The start page has two demo buttons that work offline; the Library's **Demo** menu has them too. **Play Sample Video** plays a bundled clip. **Try a Simulated TV** runs the find, approve and play steps in the app, without contacting a real TV. On Apple TV, the ready screen offers **Play Sample Video** and **Try Multiview**, with no phone needed.

## Docs

[Architecture](docs/ARCHITECTURE.md) · [Compatibility](docs/COMPATIBILITY.md) · [Roadmap](docs/ROADMAP.md) · [Testing](docs/VERIFICATION.md)

## License

MIT for original code. Bundled filter lists and libraries keep their own licenses — see [THIRD_PARTY_NOTICES.md](THIRD_PARTY_NOTICES.md).
