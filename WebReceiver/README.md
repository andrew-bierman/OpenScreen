# OpenScreen Web Receiver

Platform-agnostic HTML5 + HLS.js receiver implementing the OpenScreen Receiver Wire Protocol v2 ([`docs/receiver-wire.md`](../docs/receiver-wire.md)).

## Layout

| File | Role |
| --- | --- |
| `protocol.mjs` | Wire validation, framing and status shrinking |
| `state-machine.mjs` | Queue and Multiview rules, matching the Apple TV receiver |
| `media-slot.mjs` | One `<video>`: stall and error recovery, blocked-sound fallback |
| `captions.mjs` | Caption download, SRT conversion and the one visible caption track |
| `session.mjs` | Ownership, revisions, duplicate detection and takeover |
| `player.mjs` | Connects the state machine to the media elements |
| `bridge.mjs` | WebSocket link: a status view per controller, and reconnect with backoff |
| `receiver-app.mjs` | Page layout and startup |

Browsers block sound until someone interacts with the page. Until then video plays muted, and the status `message` says how to turn sound on.

Captions can be WebVTT or SRT, up to 2 MB of UTF-8. Only the chosen track is downloaded. A host other than the page's own must allow it with `Access-Control-Allow-Origin`, and an `https:` page cannot load `http:` captions. If a track cannot be loaded the video keeps playing, and the status `message` says so.

## Running Unit Tests

```sh
node --test 'WebReceiver/**/*.test.mjs'
node WebReceiver/tests/browser-smoke.mjs   # real playback, needs Chrome (set CHROME to its path)
```

The test suite validates all golden JSON vectors in [`Fixtures/Protocol/`](../Fixtures/Protocol/), length-prefixed framing, status shrinking, and `ReceiverStateMachine` parity.

## Running Locally

Serve the repository root with any static HTTP server (so ES module imports resolve):

```sh
python3 -m http.server 8080
```

Open `http://127.0.0.1:8080/WebReceiver/` (optionally pass `?ws=ws://127.0.0.1:9000` for a WebSocket bridge).
