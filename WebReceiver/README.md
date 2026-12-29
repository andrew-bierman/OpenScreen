# OpenScreen Web Receiver

Platform-agnostic HTML5 + HLS.js receiver implementing the OpenScreen Receiver Wire Protocol v2 ([`docs/receiver-wire.md`](../docs/receiver-wire.md)).

## Running Unit Tests

```sh
node --test WebReceiver/**/*.test.mjs
```

The test suite validates all golden JSON vectors in [`Fixtures/Protocol/`](../Fixtures/Protocol/), length-prefixed framing, status shrinking, and `ReceiverStateMachine` parity.

## Running Locally

Serve the repository root with any static HTTP server (so ES module imports resolve):

```sh
python3 -m http.server 8080
```

Open `http://127.0.0.1:8080/WebReceiver/` (optionally pass `?ws=ws://127.0.0.1:9000` for a WebSocket bridge).
