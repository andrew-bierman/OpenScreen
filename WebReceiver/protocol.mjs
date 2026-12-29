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
  return textEncoder.encode(value).byteLength;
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
  if (utf8ByteLength(hello.displayName) > 64) return false;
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
  if (utf8ByteLength(response.name) > 64) return false;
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
    if (typeof payload.title !== 'string' || utf8ByteLength(payload.title) > MAX_TITLE_BYTES) return false;
    if (payload.isPrivate !== undefined && typeof payload.isPrivate !== 'boolean') return false;
    if (payload.subtitles !== undefined) {
      if (!Array.isArray(payload.subtitles) || payload.subtitles.length > MAX_SUBTITLES) return false;
      if (!payload.subtitles.every(isValidSubtitle)) return false;
    }
    return true;
  }

  if (key === 'addView') {
    if (!isNetworkMediaUrl(payload._0)) return false;
    if (typeof payload.title !== 'string' || utf8ByteLength(payload.title) > MAX_TITLE_BYTES) return false;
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
  const chars = [...title];
  if (chars.length <= 80 && utf8ByteLength(title) <= 320) return title;
  let result = '';
  for (const ch of chars.slice(0, 79)) {
    if (utf8ByteLength(result + ch) > 317) break;
    result += ch;
  }
  return result + '…';
}

export function shrinkStatus(status) {
  const copy = structuredClone(status);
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
  if (changed) return { status: copy, shrunk: true };

  if (copy.queue && Array.isArray(copy.queue.items) && copy.queue.items.length > 0) {
    const currentIndex = copy.queue.items.findIndex((item) => item.id === copy.currentID);
    const idx = currentIndex >= 0 ? currentIndex : 0;
    if (idx > copy.queue.items.length - 1 - idx) {
      copy.queue.items.shift();
      copy.queue.firstIndex += 1;
    } else {
      copy.queue.items.pop();
    }
    return { status: copy, shrunk: true };
  }

  if (copy.subtitles !== undefined && copy.subtitles !== null) {
    delete copy.subtitles;
    delete copy.selectedSubtitle;
    return { status: copy, shrunk: true };
  }

  return { status: copy, shrunk: false };
}

export function framePacket(packet) {
  let working = structuredClone(packet);
  let body = textEncoder.encode(JSON.stringify(working));

  while (body.byteLength > WIRE_MAX_BYTES && working.status) {
    const { status, shrunk } = shrinkStatus(working.status);
    if (!shrunk) break;
    working.status = status;
    body = textEncoder.encode(JSON.stringify(working));
  }

  if (body.byteLength > WIRE_MAX_BYTES) {
    throw new RangeError(`Packet size ${body.byteLength} exceeds wire maximum ${WIRE_MAX_BYTES}`);
  }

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

function generateId() {
  if (globalThis.crypto && typeof globalThis.crypto.randomUUID === 'function') {
    return globalThis.crypto.randomUUID().toUpperCase();
  }
  return '550E8400-E29B-41D4-A716-446655440000';
}

export class ReceiverStateMachine {
  constructor(onEvent = () => {}) {
    this.onEvent = onEvent;
    this.queue = [];
    this.currentIndex = -1;
    this.phase = RECEIVER_PHASES.IDLE;
    this.position = 0;
    this.duration = null;
    this.message = null;
    this.selectedSubtitle = null;
    this.tiles = null;
    this.expandedTileID = null;
  }

  get currentItem() {
    if (this.currentIndex < 0 || this.currentIndex >= this.queue.length) return null;
    return this.queue[this.currentIndex];
  }

  apply(command) {
    if (!validateCommand(command)) {
      throw new Error('Invalid ReceiverCommand');
    }
    const [name, payload] = Object.entries(command)[0];

    switch (name) {
      case 'load': {
        this.tiles = null;
        this.expandedTileID = null;
        const item = {
          id: generateId(),
          url: payload._0,
          title: payload.title,
          isPrivate: Boolean(payload.isPrivate),
          subtitles: payload.subtitles ?? [],
        };
        this.queue = [item];
        this.currentIndex = 0;
        this.phase = RECEIVER_PHASES.LOADING;
        this.position = 0;
        this.duration = null;
        this.message = null;
        this.selectedSubtitle = null;
        this.onEvent({ type: 'load', item });
        break;
      }
      case 'enqueue': {
        const item = {
          id: generateId(),
          url: payload._0,
          title: payload.title,
          isPrivate: Boolean(payload.isPrivate),
          subtitles: payload.subtitles ?? [],
        };
        this.queue.push(item);
        if (this.currentIndex === -1 && !this.tiles) {
          this.currentIndex = 0;
          this.phase = RECEIVER_PHASES.LOADING;
          this.position = 0;
          this.selectedSubtitle = null;
          this.onEvent({ type: 'load', item });
        }
        break;
      }
      case 'play': {
        if (this.currentItem) {
          this.phase = RECEIVER_PHASES.PLAYING;
          this.onEvent({ type: 'play' });
        }
        break;
      }
      case 'pause': {
        if (this.currentItem) {
          this.phase = RECEIVER_PHASES.PAUSED;
          this.onEvent({ type: 'pause' });
        }
        break;
      }
      case 'seek': {
        if (this.currentItem) {
          this.position = payload._0;
          this.onEvent({ type: 'seek', position: this.position });
        }
        break;
      }
      case 'stop': {
        this.queue = this.queue.filter((item) => !item.isPrivate);
        this.currentIndex = -1;
        this.tiles = null;
        this.expandedTileID = null;
        this.phase = RECEIVER_PHASES.IDLE;
        this.position = 0;
        this.duration = null;
        this.selectedSubtitle = null;
        this.onEvent({ type: 'stop' });
        break;
      }
      case 'next': {
        if (this.currentIndex + 1 < this.queue.length) {
          this.currentIndex += 1;
          this.phase = RECEIVER_PHASES.LOADING;
          this.position = 0;
          this.selectedSubtitle = null;
          this.onEvent({ type: 'load', item: this.currentItem });
        } else {
          this.phase = RECEIVER_PHASES.ENDED;
        }
        break;
      }
      case 'retryCurrent': {
        if (this.currentItem) {
          this.phase = RECEIVER_PHASES.LOADING;
          this.position = 0;
          this.onEvent({ type: 'load', item: this.currentItem });
        }
        break;
      }
      case 'removeCurrent': {
        if (this.currentItem) {
          this.queue.splice(this.currentIndex, 1);
          if (this.queue.length === 0) {
            this.currentIndex = -1;
            this.phase = RECEIVER_PHASES.IDLE;
            this.position = 0;
            this.selectedSubtitle = null;
            this.onEvent({ type: 'stop' });
          } else {
            this.currentIndex = Math.min(this.currentIndex, this.queue.length - 1);
            this.phase = RECEIVER_PHASES.LOADING;
            this.position = 0;
            this.selectedSubtitle = null;
            this.onEvent({ type: 'load', item: this.currentItem });
          }
        }
        break;
      }
      case 'playItem': {
        const idx = this.queue.findIndex((item) => item.id === payload._0);
        if (idx >= 0) {
          this.currentIndex = idx;
          this.phase = RECEIVER_PHASES.LOADING;
          this.position = 0;
          this.selectedSubtitle = null;
          this.onEvent({ type: 'load', item: this.currentItem });
        }
        break;
      }
      case 'removeItem': {
        const idx = this.queue.findIndex((item) => item.id === payload._0);
        if (idx >= 0) {
          const removingCurrent = idx === this.currentIndex;
          this.queue.splice(idx, 1);
          if (this.queue.length === 0) {
            this.currentIndex = -1;
            this.phase = RECEIVER_PHASES.IDLE;
            this.selectedSubtitle = null;
            this.onEvent({ type: 'stop' });
          } else if (removingCurrent) {
            this.currentIndex = Math.min(idx, this.queue.length - 1);
            this.phase = RECEIVER_PHASES.LOADING;
            this.selectedSubtitle = null;
            this.onEvent({ type: 'load', item: this.currentItem });
          } else if (idx < this.currentIndex) {
            this.currentIndex -= 1;
          }
        }
        break;
      }
      case 'selectSubtitle': {
        const current = this.currentItem;
        if (current && current.id === payload.itemID) {
          const index = payload._0 ?? null;
          if (index === null || index < current.subtitles.length) {
            this.selectedSubtitle = index;
            this.onEvent({ type: 'selectSubtitle', index });
          }
        }
        break;
      }
      case 'addView': {
        this.queue = [];
        this.currentIndex = -1;
        this.tiles = this.tiles ?? [];
        if (this.tiles.length < MULTIVIEW_LIMIT) {
          const tile = {
            id: generateId(),
            url: payload._0,
            title: payload.title,
            isPrivate: Boolean(payload.isPrivate),
            phase: RECEIVER_PHASES.LOADING,
            message: null,
            hasAudio: this.tiles.length === 0,
          };
          this.tiles.push(tile);
          this.phase = RECEIVER_PHASES.MULTIVIEW;
          this.onEvent({ type: 'addView', tile });
        }
        break;
      }
      case 'removeView': {
        if (this.tiles) {
          this.tiles = this.tiles.filter((tile) => tile.id !== payload._0);
          if (this.expandedTileID === payload._0) this.expandedTileID = null;
          if (this.tiles.length === 0) {
            this.tiles = null;
            this.phase = RECEIVER_PHASES.IDLE;
          } else if (!this.tiles.some((tile) => tile.hasAudio)) {
            this.tiles[0].hasAudio = true;
          }
          this.onEvent({ type: 'removeView', id: payload._0 });
        }
        break;
      }
      case 'focusAudio': {
        if (this.tiles) {
          for (const tile of this.tiles) {
            tile.hasAudio = tile.id === payload._0;
          }
          this.onEvent({ type: 'focusAudio', id: payload._0 });
        }
        break;
      }
      case 'expandView': {
        if (this.tiles && this.tiles.some((tile) => tile.id === payload._0)) {
          this.expandedTileID = payload._0;
          this.onEvent({ type: 'expandView', id: payload._0 });
        }
        break;
      }
      case 'retryView': {
        const tile = this.tiles?.find((entry) => entry.id === payload._0);
        if (tile) {
          tile.phase = RECEIVER_PHASES.LOADING;
          tile.message = null;
          this.onEvent({ type: 'retryView', id: tile.id });
        }
        break;
      }
      case 'restoreGrid': {
        this.expandedTileID = null;
        this.onEvent({ type: 'restoreGrid' });
        break;
      }
      case 'exitMultiview': {
        this.tiles = null;
        this.expandedTileID = null;
        this.phase = RECEIVER_PHASES.IDLE;
        this.onEvent({ type: 'exitMultiview' });
        break;
      }
      case 'status':
        break;
    }

    return this.snapshot();
  }

  snapshot() {
    const count = this.queue.length;
    const current = Math.max(0, this.currentIndex);
    const start = Math.max(0, Math.min(current - Math.floor(QUEUE_WINDOW_LIMIT / 2), count - QUEUE_WINDOW_LIMIT));
    const end = Math.min(count, start + QUEUE_WINDOW_LIMIT);
    const windowItems = this.queue.slice(start, end).map((item) => ({
      id: item.id,
      title: item.title,
    }));

    const item = this.currentItem;
    const status = {
      phase: this.phase,
      position: this.position,
      queueCount: count,
      queue: {
        firstIndex: start,
        items: windowItems,
      },
    };

    if (this.duration !== null && this.duration > 0) status.duration = this.duration;
    if (this.message) status.message = this.message;
    if (item) {
      status.currentTitle = item.title;
      status.currentID = item.id;
      if (item.subtitles.length > 0) {
        status.subtitles = item.subtitles.map((sub) => ({
          label: sub.label,
          language: sub.language,
        }));
      }
      if (this.selectedSubtitle !== null) {
        status.selectedSubtitle = this.selectedSubtitle;
      }
    }
    if (this.tiles) {
      status.multiviewLimit = MULTIVIEW_LIMIT;
      status.tiles = this.tiles.map((tile) => ({
        id: tile.id,
        title: tile.title,
        phase: tile.phase,
        message: tile.message,
        hasAudio: tile.hasAudio,
      }));
      if (this.expandedTileID) status.expandedTileID = this.expandedTileID;
    }

    return status;
  }
}
