# Authorized test media

All committed media was generated from FFmpeg testsrc2 and a synthesized sine tone by `scripts/generate-fixtures.py`. It contains no borrowed footage, music or brand assets and is offered under the repository MIT license. The FFmpeg executable is a development tool, not shipped in the app/repository; its own license remains separate.

Regenerate with `uv run --with imageio-ffmpeg==0.6.0 python scripts/generate-fixtures.py` (or an equivalent reviewed local FFmpeg). Run `python3 scripts/serve-fixtures.py`; add `--lan` only on a trusted test network when a physical TV needs to fetch the media. Use the Mac's LAN address from the phone/TV; loopback addresses refer to each device itself.

The Demo Setup clips in `Apps/DemoMedia` ship in both apps. They are also original synthetic media under the MIT license, made by `scripts/generate-demo-media.py` (run it the same way).

Endpoints: `/` progressive video, `/dynamic` delayed DOM insertion, `/embedded` cross-origin localhost iframe, `/hls` master/media playlist, `/live` sliding HLS test window, `/captioned` video with two caption tracks (`?late=tracks` or `?late=source` delays one part), `/captioned-frame` plain video beside a captioned frame (`?same` shares its source), `/remote` three framed long videos, the first with captions, for the TV remote journey, `/slow` page that takes 15 seconds, `/redirect` HTTP 302, `/expired.mp4` HTTP 403, `/broken.mp4` invalid body, `/session.mp4` requires the authorized fixture cookie, `/popup` pop-up target. The intentional new-window link and ad script are compatibility/protection probes. The synthetic live stream loops discontinuous finite segments; it does not model every production live encoder.

Server is local-only by default, never logs URLs/cookies, supports byte ranges and CORS. Tests should pair unwanted-request blocking with successful video discovery/playback. No TLS, DRM, external credentials or relay services are involved.
