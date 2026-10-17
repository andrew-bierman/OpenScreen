# Qualify native Multiview

Implemented simulator slice: up to four independent AVPlayers on native OpenScreenTV, selected audio, fullscreen/grid, retry/remove, persistent phone controls and direct TV ownership. This is not IP multicast, synchronized playback or universal receiver support.

Physical gate: test two/four H.264 and HEVC streams at realistic bitrates/resolutions on named Apple TV generations; record sustained progress, buffering, memory/thermal behavior, audio selection and TV remote/VoiceOver operation. Do not claim four 4K streams from four small simulator fixtures. Qualify concurrent live windows and source expiry independently.

Remaining deterministic coverage: remove primary/final tile then exit and explicit Retry/Next; paused exit; mixed private/public enqueue/add provenance; old status payload decode. Existing natural-end-on-exit regression and actual Bonjour/TLS private cleanup are covered.

Apple's [AVMultiviewManager](https://developer.apple.com/documentation/avkit/avmultiviewmanager) is a visionOS API and explicitly unavailable in the installed tvOS SDK. This implementation uses public AVPlayer/AVKit. Google's [receiver features](https://developers.google.com/cast/docs/web_receiver/core_features) document one media element, so default Cast does not automatically inherit this feature.
