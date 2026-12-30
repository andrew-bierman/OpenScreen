/**
 * OpenScreen Receiver Wire Protocol (v2) implementation for WebReceiver.
 * Mirrors Sources/CastCore/ReceiverCommand.swift, ReceiverCapabilities.swift,
 * ReceiverWireLimit.swift, and Apps/SharedReceiver/ReceiverWire.swift.
 */

export const PROTOCOL_VERSION = 2;
export const WIRE_MAX_BYTES = 16_384;
export const ENVELOPE_RESERVE_BYTES = 1_024;
export const MAX_TITLE_BYTES = 2_048;
export const MAX_SUBTITLES = 16;
export const MAX_SEEK_SECONDS = 31_536_000;
export const QUEUE_WINDOW_LIMIT = 25;
export const MULTIVIEW_LIMIT = 4;
/** Matches the Apple TV receiver's `ReceiverSessionAuthority(maxQueueItems: 100)`. */
export const MAX_QUEUE_ITEMS = 100;

export const RECEIVER_PHASES = Object.freeze({
  IDLE: 'Idle',
  LOADING: 'Loading',
  PLAYING: 'Playing',
  BUFFERING: 'Buffering',
  PAUSED: 'Paused',
  ENDED: 'Ended',
  FAILED: 'Failed',
  MULTIVIEW: 'Multiview',
});

export const PAIRING_DECISIONS = new Set(['waiting', 'accepted', 'declined', 'busy']);

export const WEB_RECEIVER_CAPABILITIES = Object.freeze({
  family: 'webReceiver',
  formats: ['hls', 'progressive'],
  browserCredentials: false,
  directPlayback: true,
  supportsMultiview: true,
  supportsSubtitles: true,
  supportsQueueRevision: true,
  maxMultiviewTiles: MULTIVIEW_LIMIT,
  protocolVersion: PROTOCOL_VERSION,
});

const UUID_RE = /^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$/i;
const FINGERPRINT_RE = /^[0-9a-f]{64}$/;
const CONTROL_CHAR_RE = /[\u0000-\u001f\u007f-\u009f]/;
const SUPPORTED_SUBTITLE_FORMATS = new Set(['vtt', 'srt', 'ttml', 'ass']);

const textEncoder = new TextEncoder();
const textDecoder = new TextDecoder();

export function utf8ByteLength(value) {
  if (typeof value !== 'string') {
    return textEncoder.encode(value).byteLength;
  }
  let bytes = 0;
  for (let i = 0; i < value.length; i += 1) {
    const code = value.charCodeAt(i);
    if (code < 0x80) {
      bytes += 1;
    } else if (code < 0x800) {
      bytes += 2;
    } else if (code >= 0xd800 && code <= 0xdbff && i + 1 < value.length) {
      const next = value.charCodeAt(i + 1);
      if (next >= 0xdc00 && next <= 0xdfff) {
        bytes += 4;
        i += 1;
      } else {
        bytes += 3;
      }
    } else {
      bytes += 3;
    }
  }
  return bytes;
}

/** Provably O(1) for strings clearly below (len*3 <= max) or above (len > max) the UTF-8 byte cap. */
export function fitsUtf8Bytes(value, maxBytes) {
  if (typeof value !== 'string') {
    return utf8ByteLength(value) <= maxBytes;
  }
  if (value.length > maxBytes) return false;
  if (value.length * 3 <= maxBytes) return true;
  return utf8ByteLength(value) <= maxBytes;
}

export function isValidUuid(value) {
  return typeof value === 'string' && UUID_RE.test(value);
}

export function isNetworkMediaUrl(rawUrl) {
  if (typeof rawUrl !== 'string' || rawUrl.length === 0) return false;
  let parsed;
  try {
    parsed = new URL(rawUrl);
  } catch {
    return false;
  }
  if (parsed.protocol !== 'http:' && parsed.protocol !== 'https:') return false;
  if (parsed.username || parsed.password) return false;
  return parsed.hostname.length > 0;
}

export function isValidSubtitle(sub) {
  if (!sub || typeof sub !== 'object') return false;
  if (!isNetworkMediaUrl(sub.url)) return false;
  if (typeof sub.language !== 'string' || sub.language.trim().length === 0) return false;
  if (typeof sub.label !== 'string' || sub.label.trim().length === 0) return false;
  if (sub.format !== undefined && sub.format !== null) {
    if (typeof sub.format !== 'string' || !SUPPORTED_SUBTITLE_FORMATS.has(sub.format)) {
      return false;
    }
  }
  return true;
}

export function validatePairingHello(hello) {
  if (!hello || typeof hello !== 'object') return false;
  if (hello.protocolVersion !== PROTOCOL_VERSION) return false;
  if (!isValidUuid(hello.requestID)) return false;
  if (typeof hello.requiresApproval !== 'boolean') return false;
  if (typeof hello.displayName !== 'string') return false;
  const trimmed = hello.displayName.trim();
  if (trimmed.length === 0) return false;
  if (!fitsUtf8Bytes(hello.displayName, 64)) return false;
  if (CONTROL_CHAR_RE.test(hello.displayName)) return false;
  return true;
}

export function validatePairingResponse(response) {
  if (!response || typeof response !== 'object') return false;
  if (response.protocolVersion !== PROTOCOL_VERSION) return false;
  if (!isValidUuid(response.requestID)) return false;
  if (!PAIRING_DECISIONS.has(response.decision)) return false;
  if (typeof response.receiverFingerprint !== 'string' || !FINGERPRINT_RE.test(response.receiverFingerprint)) {
    return false;
  }
  if (typeof response.name !== 'string' || response.name.length === 0) return false;
  if (!fitsUtf8Bytes(response.name, 64)) return false;
  if (CONTROL_CHAR_RE.test(response.name)) return false;
  return true;
}

const PARAMETERLESS_COMMANDS = new Set([
  'restoreGrid',
  'exitMultiview',
  'next',
  'retryCurrent',
  'removeCurrent',
  'play',
  'pause',
  'stop',
  'status',
]);

const UUID_COMMANDS = new Set([
  'removeView',
  'focusAudio',
  'expandView',
  'retryView',
  'playItem',
  'removeItem',
]);

export function validateCommand(command) {
  if (!command || typeof command !== 'object' || Array.isArray(command)) return false;
  const keys = Object.keys(command);
  if (keys.length !== 1) return false;

  const key = keys[0];
  const payload = command[key];
  if (!payload || typeof payload !== 'object' || Array.isArray(payload)) return false;

  if (PARAMETERLESS_COMMANDS.has(key)) {
    return Object.keys(payload).length === 0;
  }

  if (UUID_COMMANDS.has(key)) {
    return isValidUuid(payload._0);
  }

  if (key === 'load' || key === 'enqueue') {
    if (!isNetworkMediaUrl(payload._0)) return false;
    if (typeof payload.title !== 'string' || !fitsUtf8Bytes(payload.title, MAX_TITLE_BYTES)) return false;
    if (payload.isPrivate !== undefined && typeof payload.isPrivate !== 'boolean') return false;
    if (payload.subtitles !== undefined) {
      if (!Array.isArray(payload.subtitles) || payload.subtitles.length > MAX_SUBTITLES) return false;
      if (!payload.subtitles.every(isValidSubtitle)) return false;
    }
    return true;
  }

  if (key === 'addView') {
    if (!isNetworkMediaUrl(payload._0)) return false;
    if (typeof payload.title !== 'string' || !fitsUtf8Bytes(payload.title, MAX_TITLE_BYTES)) return false;
    if (payload.isPrivate !== undefined && typeof payload.isPrivate !== 'boolean') return false;
    return true;
  }

  if (key === 'seek') {
    const value = payload._0;
    return typeof value === 'number' && Number.isFinite(value) && value >= 0 && value <= MAX_SEEK_SECONDS;
  }

  if (key === 'selectSubtitle') {
    if (!isValidUuid(payload.itemID)) return false;
    const idx = payload._0;
    if (idx === undefined || idx === null) return true;
    return Number.isInteger(idx) && idx >= 0 && idx < MAX_SUBTITLES;
  }

  return false;
}

export function shortenTitle(title) {
  if (typeof title !== 'string') return title;
  // Every UTF-16 unit encodes to <= 3 UTF-8 bytes (surrogate pairs encode 4 bytes across 2 units),
  // so <= 80 UTF-16 units is provably <= 80 code points and <= 240 UTF-8 bytes.
  if (title.length <= 80) return title;

  let codePoints = 0;
  let bytes = 0;
  let cutIndex = 0;
  for (let i = 0; i < title.length; ) {
    const code = title.charCodeAt(i);
    let step = 1;
    let charBytes;
    if (code < 0x80) {
      charBytes = 1;
    } else if (code < 0x800) {
      charBytes = 2;
    } else if (code >= 0xd800 && code <= 0xdbff && i + 1 < title.length) {
      const next = title.charCodeAt(i + 1);
      if (next >= 0xdc00 && next <= 0xdfff) {
        step = 2;
        charBytes = 4;
      } else {
        charBytes = 3;
      }
    } else {
      charBytes = 3;
    }

    const nextCodePoints = codePoints + 1;
    const nextBytes = bytes + charBytes;
    if (nextCodePoints > 80 || nextBytes > 320) {
      return `${title.slice(0, cutIndex)}…`;
    }
    codePoints = nextCodePoints;
    bytes = nextBytes;
    i += step;
    if (codePoints <= 79 && bytes <= 317) {
      cutIndex = i;
    }
  }
  return title;
}

function shrinkStatusInPlace(copy) {
  let changed = false;

  if (typeof copy.currentTitle === 'string') {
    const shortened = shortenTitle(copy.currentTitle);
    if (shortened !== copy.currentTitle) {
      copy.currentTitle = shortened;
      changed = true;
    }
  }
  if (Array.isArray(copy.tiles)) {
    for (const tile of copy.tiles) {
      if (typeof tile.title === 'string') {
        const shortened = shortenTitle(tile.title);
        if (shortened !== tile.title) {
          tile.title = shortened;
          changed = true;
        }
      }
    }
  }
  if (changed) return true;

  if (copy.queue && Array.isArray(copy.queue.items) && copy.queue.items.length > 0) {
    const currentIndex = copy.queue.items.findIndex((item) => item.id === copy.currentID);
    const idx = currentIndex >= 0 ? currentIndex : 0;
    if (idx > copy.queue.items.length - 1 - idx) {
      copy.queue.items.shift();
      copy.queue.firstIndex += 1;
    } else {
      copy.queue.items.pop();
    }
    return true;
  }

  if (copy.subtitles !== undefined && copy.subtitles !== null) {
    delete copy.subtitles;
    delete copy.selectedSubtitle;
    return true;
  }

  return false;
}

export function shrinkStatus(status) {
  const copy = structuredClone(status);
  return { status: copy, shrunk: shrinkStatusInPlace(copy) };
}

/** Encodes a packet as UTF-8-bounded JSON text, shrinking an oversized status in place on one clone. */
export function encodePacketText(packet) {
  let text = JSON.stringify(packet);
  if (fitsUtf8Bytes(text, WIRE_MAX_BYTES)) return text;

  if (packet && typeof packet === 'object' && packet.status) {
    const working = { ...packet, status: structuredClone(packet.status) };
    while (!fitsUtf8Bytes(text, WIRE_MAX_BYTES)) {
      if (!shrinkStatusInPlace(working.status)) break;
      text = JSON.stringify(working);
    }
  }

  const byteLength = utf8ByteLength(text);
  if (byteLength > WIRE_MAX_BYTES) {
    throw new RangeError(`Packet size ${byteLength} exceeds wire maximum ${WIRE_MAX_BYTES}`);
  }
  return text;
}

/** Encodes a packet as UTF-8 JSON, sending less of an oversized status rather than failing. */
export function encodePacket(packet) {
  return textEncoder.encode(encodePacketText(packet));
}

export function framePacket(packet) {
  const body = encodePacket(packet);
  const frame = new Uint8Array(4 + body.byteLength);
  const view = new DataView(frame.buffer);
  view.setUint32(0, body.byteLength, false);
  frame.set(body, 4);
  return frame;
}

export function parseLengthPrefixedFrame(frameBytes) {
  if (!(frameBytes instanceof Uint8Array) || frameBytes.byteLength < 4) {
    return null;
  }
  const view = new DataView(frameBytes.buffer, frameBytes.byteOffset, frameBytes.byteLength);
  const size = view.getUint32(0, false);
  if (size < 1 || size > WIRE_MAX_BYTES) return null;
  if (frameBytes.byteLength < 4 + size) return null;
  const jsonText = textDecoder.decode(frameBytes.subarray(4, 4 + size));
  try {
    return JSON.parse(jsonText);
  } catch {
    return null;
  }
}
