# OpenScreen Receiver Wire Protocol (v2)

This document specifies the platform-agnostic **OpenScreen Receiver Wire** protocol (`protocolVersion: 2`) shared across Apple TV (`OpenScreenTV` / `SharedReceiver`), Web Receiver (`WebReceiver/`), Android TV / Google TV (`Media3` companion target), and Google Cast parity mapping.

Golden JSON test vectors live in [`Fixtures/Protocol/`](../Fixtures/Protocol/) and are validated by both `CastCoreTests` and `WebReceiver` unit tests.

---

## 1. Discovery & Transport

| Channel | DNS-SD Service Type | Transport | Purpose |
| --- | --- | --- | --- |
| Command & Status | `_openscreen._tcp` | Authenticated TLS 1.3 TCP (or WSS bridge for Web) | Length-prefixed JSON `ReceiverPacket` exchange |
| Pairing Approval | `_openscreen2._tcp` | TLS 1.3 TCP | `PairingHello` / `PairingResponse` trust handshake |

> **Security invariant:** Receiver Wire packets are confined to an authenticated channel. Never log raw packet contents, URLs, or private playback titles.

---

## 2. Length-Prefixed Framing

Every frame on the TCP/TLS stream consists of:

1. **4-byte unsigned big-endian integer** (`UInt32`) specifying the byte length of the JSON payload.
2. **UTF-8 JSON payload** of exact length `N`.

### Size Limits (`ReceiverWireLimit`)

| Constant | Value (bytes) | Meaning |
| --- | --- | --- |
| `maximum` | `16384` | Maximum allowed JSON payload size per frame |
| `envelopeReserve` | `1024` | Reserve kept for packet wrapper and session metadata |
| Valid header range | `1 ... 16384` | Frames with length `0` or `> 16384` MUST be rejected |

When `ReceiverCommand` is checked with `ReceiverWireLimit.fits(_:)`, the encoded command size plus `1024` must be `<= 16384`.

---

## 3. Packet Envelope (`ReceiverPacket`)

All wire messages are wrapped in a JSON object with one or more optional top-level keys:

```json
{
  "hello": { ... },
  "approval": { ... },
  "command": { ... },
  "status": { ... },
  "sessionCommand": { ... },
  "sessionResponse": { ... }
}
```

---

## 4. Pairing Handshake (`PairingWire`)

### `PairingHello`

Sent by the controller to initiate or verify trust:

```json
{
  "protocolVersion": 2,
  "requestID": "550E8400-E29B-41D4-A716-446655440000",
  "displayName": "Living Room iPhone",
  "requiresApproval": true
}
```

Validation rules:
- `protocolVersion` MUST equal `2`.
- `displayName` trimmed of whitespace/newlines MUST be non-empty, `<= 64` UTF-8 bytes, and contain no Unicode control characters.

### `PairingResponse`

Returned by the receiver:

```json
{
  "protocolVersion": 2,
  "requestID": "550E8400-E29B-41D4-A716-446655440000",
  "decision": "accepted",
  "receiverFingerprint": "0123456789abcdef0123456789abcdef0123456789abcdef0123456789abcdef",
  "name": "Living Room TV"
}
```

Validation rules:
- `protocolVersion` MUST equal `2`.
- `decision` MUST be one of: `"waiting"`, `"accepted"`, `"declined"`, `"busy"`.
- `receiverFingerprint` MUST be exactly `64` lowercase hexadecimal characters (`[0-9a-f]{64}`).
- `name` MUST be non-empty, `<= 64` UTF-8 bytes, and contain no Unicode control characters.

---

## 5. Commands (`ReceiverCommand`)

`ReceiverCommand` encodes as a single-key JSON object whose key is the command name.
Unlabeled associated values use `"_0"`. Parameterless commands encode as `{}`.

### Media & Queue Commands

| Command | Payload Schema | Validation |
| --- | --- | --- |
| `load` | `{"_0": "<url>", "title": "<string>", "isPrivate"?: true, "subtitles"?: [ReceiverSubtitle]}` | `http`/`https` URL without credentials; `title` `<= 2048` UTF-8 bytes; `subtitles.length <= 16` |
| `enqueue` | `{"_0": "<url>", "title": "<string>", "isPrivate"?: true, "subtitles"?: [ReceiverSubtitle]}` | Same as `load` |
| `addView` | `{"_0": "<url>", "title": "<string>", "isPrivate"?: true}` | `http`/`https` URL without credentials; `title` `<= 2048` UTF-8 bytes |
| `playItem` | `{"_0": "<UUID>"}` | Requires `ReceiverStatus.queue != null` |
| `removeItem` | `{"_0": "<UUID>"}` | Requires `ReceiverStatus.queue != null` |
| `next` | `{}` | Advance to next queue item |
| `retryCurrent` | `{}` | Reload current item |
| `removeCurrent` | `{}` | Remove current item and advance |

### `ReceiverSubtitle`

```json
{
  "url": "https://example.org/captions/en.vtt",
  "language": "en",
  "label": "English",
  "format": "vtt"
}
```

`format` is `"vtt"` or `"srt"`. Without it, the file extension decides. Every receiver converts SRT the same way: [`srt-conversion.json`](../Fixtures/Protocol/srt-conversion.json) holds the expected WebVTT and errors, and `CastCoreTests` and `WebReceiver` both replay it.

### Playback & Subtitle Commands

| Command | Payload Schema | Validation |
| --- | --- | --- |
| `play` | `{}` | Resume playback |
| `pause` | `{}` | Pause playback |
| `seek` | `{"_0": <number>}` | Finite number in `0 ... 31536000` (seconds) |
| `stop` | `{}` | Stop playback and clear the queue |
| `status` | `{}` | Request immediate `ReceiverStatus` snapshot |
| `selectSubtitle` | `{"_0"?: <int\|null>, "itemID": "<UUID>"}` | When `_0` is non-null, integer in `0 ..< 16`; ignored if `itemID` is not current |

### Multiview Commands

| Command | Payload Schema | Purpose |
| --- | --- | --- |
| `removeView` | `{"_0": "<UUID>"}` | Remove tile |
| `focusAudio` | `{"_0": "<UUID>"}` | Unmute target tile and mute others |
| `expandView` | `{"_0": "<UUID>"}` | Expand tile to full-screen |
| `retryView` | `{"_0": "<UUID>"}` | Reload failed tile |
| `restoreGrid` | `{}` | Return from expanded tile to multiview grid |
| `exitMultiview` | `{}` | Exit multiview and return to idle |

---

## 6. Status (`ReceiverStatus`)

Receivers emit `ReceiverStatus` snapshots containing:

- `phase` (`string`): `"Idle"`, `"Loading"`, `"Playing"`, `"Buffering"`, `"Paused"`, `"Ended"`, `"Failed"`, or `"Multiview"`.
- `position` (`number`, default `0`): current playback position in seconds.
- `duration` (`number?`): total duration in seconds when known and `> 0`.
- `message` (`string?`): user-facing error/status message.
- `queueCount` (`int`, default `0`): total items in the receiver queue.
- `currentTitle` (`string?`), `currentID` (`UUID?`).
- `multiviewLimit` (`int?`): send it in every status, even when idle, because the phone offers Multiview only when it is present.
- `tiles` (`[ReceiverTileStatus]?`), `expandedTileID` (`UUID?`).
- `queue` (`ReceiverQueueWindow?`): `{ "firstIndex": <int>, "items": [{ "id": "<UUID>", "title": "<string>" }] }` (window capped at `25` items). Presence indicates `supportsItemCommands`.
- `subtitles` (`[ReceiverSubtitleLabel]?`): `[{ "label": "<string>", "language": "<string>" }]`.
- `selectedSubtitle` (`int?`): active subtitle index.

### Status Shrinking

If an encoded `ReceiverPacket` containing `status` exceeds `16384` bytes, the sender/receiver MUST shrink it iteratively:
1. Shorten `currentTitle` and `tiles[*].title` to at most `80` characters / `320` UTF-8 bytes (`…` suffix).
2. Drop the `queue.items` entry farthest from `currentID` (incrementing `firstIndex` when dropping from the front).
3. Drop `subtitles` and `selectedSubtitle`.

---

## 7. Session Reconciliation (`SessionCommandMetadata` / `SessionResponseWire`)

For multi-controller queue ownership and idempotency (`CastCore/SessionReconciliation.swift`):

Identifiers are objects, not plain strings: Swift encodes `SessionID`, `ControllerID` and `OperationID` as `{ "rawValue": "<string>" }`, holding 1 to 256 UTF-8 bytes. A revision is `{ "value": <uint64> }`.

**`sessionCommand`** accompanies `command`:

```json
{
  "sessionID": { "rawValue": "<session>" },
  "expectedRevision": { "value": 4 },
  "operationID": { "rawValue": "<unique per command>" },
  "takeover": false
}
```

`expectedRevision` is optional. `takeover` is required.

**`sessionResponse`** accompanies the `status` that answers a command:

```json
{
  "sessionID": { "rawValue": "<session>" },
  "revision": { "value": 5 },
  "activeControllerID": { "rawValue": "<owner>" },
  "acknowledgedOperationID": { "rawValue": "<operationID>" },
  "updatedAt": 820454400.0,
  "outcome": { "applied": {} }
}
```

- `updatedAt` is seconds since 2001-01-01 UTC, and must not go back within a session.
- `activeControllerID` is absent while nobody owns the session.
- `outcome` is `{ "applied": {} }`, `{ "duplicate": {} }` or `{ "rejected": { "_0": <reason> } }`. The reason is one of `{ "invalidCommand": {} }`, `{ "sessionMismatch": { "expected", "received" } }`, `{ "staleRevision": { "current", "expected" } }` or `{ "controllerConflict": { "activeController", "requestingController" } }`.

[`session-reconciliation.json`](../Fixtures/Protocol/session-reconciliation.json) holds the expected answers. `CastCoreTests` and `WebReceiver` both replay it.

### WebSocket bridge

A browser cannot check a phone's TLS identity, so the bridge does that and names the phone:

- The bridge adds `"controllerID": "<string>"` beside `command`. It MUST take this from the authenticated peer and never copy it from what the phone sent. The receiver puts the same `controllerID` on packets meant for that phone.
- The bridge sends `{ "controllerID": "<string>", "disconnected": true }` when a phone leaves. A lost WebSocket counts as every phone on it leaving.
- A bridge that serves one sender can leave `controllerID` out.
- A packet without a `controllerID` is for a sender that is not named, and shows private titles only if that sender owns the session.

---

## 8. Receiver Capabilities (`ReceiverCapabilities`)

`CastCore.ReceiverCapabilities` models each target family's wire and media capabilities:

| Family | Formats | `browserCredentials` | `directPlayback` | `supportsMultiview` | `supportsSubtitles` | `supportsQueueRevision` | `maxMultiviewTiles` |
| --- | --- | --- | --- | --- | --- | --- | --- |
| `appleTV` | `hls`, `progressive` | `false` | `true` | `true` | `true` | `true` | `4` |
| `googleCast` | `hls`, `progressive`, `dash` | `false` | `true` | `false` | `true` | `false` | `1` |
| `androidTV` | `hls`, `progressive`, `dash` | `false` | `true` | `true` | `true` | `true` | `4` |
| `webReceiver` | `hls`, `progressive` | `false` | `true` | `true` | `true` | `true` | `4` |

---

## 9. Non-Apple Target Parity

- **Web Receiver (`WebReceiver/`)**: HTML5 `<video>` + HLS.js receiver with queue auto-advance, Multiview, bounded stall and error recovery, and a self-reconnecting WebSocket bridge, implementing `ReceiverCommand` validation, `ReceiverStatus` state machine, length-prefixed framing helpers, and `Fixtures/Protocol/` golden vector verification via `node --test`.
- **Android TV / Google TV (`Media3`)**: Targets `.androidTV` capabilities with NSD discovery (`_openscreen._tcp`, `_openscreen2._tcp`) and the same `Fixtures/Protocol/` golden vectors.
