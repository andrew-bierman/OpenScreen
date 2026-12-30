/**
 * Receiver playback state, kept free of DOM access so it runs under `node --test`.
 * Mirrors Apps/tvOS/ReceiverHost+Commands.swift, Apps/tvOS/MultiviewPlayback.swift and the queue rules of
 * Sources/CastCore/SessionReconciliation.swift.
 */
import {
  MAX_QUEUE_ITEMS,
  MULTIVIEW_LIMIT,
  QUEUE_WINDOW_LIMIT,
  RECEIVER_PHASES,
  shortenTitle,
  validateCommand,
} from './protocol.mjs';

export const DUPLICATE_VIEW_NOTICE = 'This exact source is already in Multiview.';
export const CAPTIONS_FAILED_MESSAGE =
  'The receiver could not load these captions. Choose another track or turn captions off.';
export const REDACTED_TITLE = 'Private source';
export const VIEW_LIMIT_NOTICE = 'Multiview supports up to four streams. Remove a stream first.';

/** Queue commands wait until Multiview closes, because the grid owns playback. */
export const HELD_DURING_MULTIVIEW = new Set([
  'next',
  'retryCurrent',
  'removeCurrent',
  'seek',
  'playItem',
  'removeItem',
  'selectSubtitle',
]);

/** Uppercase UUID, as Swift encodes it. `randomUUID` is missing on plain-HTTP LAN origins, `getRandomValues` is not. */
export function generateId(crypto = globalThis.crypto) {
  if (typeof crypto.randomUUID === 'function') return crypto.randomUUID().toUpperCase();
  const bytes = crypto.getRandomValues(new Uint8Array(16));
  bytes[6] = (bytes[6] & 0x0f) | 0x40;
  bytes[8] = (bytes[8] & 0x3f) | 0x80;
  const hex = [...bytes].map((byte) => byte.toString(16).padStart(2, '0')).join('').toUpperCase();
  return [hex.slice(0, 8), hex.slice(8, 12), hex.slice(12, 16), hex.slice(16, 20), hex.slice(20)].join('-');
}

// Swift compares UUIDs by value, so either letter case identifies the same item.
export const sameId = (a, b) => typeof a === 'string' && typeof b === 'string' && a.toUpperCase() === b.toUpperCase();

function makeItem(payload) {
  return {
    id: generateId(),
    url: payload._0,
    title: payload.title,
    isPrivate: Boolean(payload.isPrivate),
    subtitles: payload.subtitles ?? [],
  };
}

export class ReceiverStateMachine {
  constructor(onEvent = () => {}) {
    this.onEvent = onEvent;
    this.queue = [];
    this.currentIndex = -1;
    /** True while the primary player holds the current item. A stopped player can keep its queue. */
    this.loaded = false;
    /** The current item changed behind the grid, so it loads once the grid closes. */
    this.loadDeferred = false;
    this.phase = RECEIVER_PHASES.IDLE;
    this.position = 0;
    this.duration = null;
    this.message = null;
    this.selectedSubtitle = null;
    this.captionMessage = null;
    this.tiles = null;
    this.expandedTileID = null;
    this.notice = null;
    /** The viewer paused playback, so nothing may resume it until `play` or a new load. */
    this.userPaused = false;
  }

  get currentItem() {
    return this.queue[this.currentIndex] ?? null;
  }

  tile(id) {
    return this.tiles?.find((entry) => sameId(entry.id, id)) ?? null;
  }

  apply(command) {
    if (!validateCommand(command)) {
      throw new Error('Invalid ReceiverCommand');
    }
    const [name, payload] = Object.entries(command)[0];
    if (this.tiles && HELD_DURING_MULTIVIEW.has(name)) return this.snapshot();

    switch (name) {
      case 'load':
        this.#closeMultiview();
        this.queue = [makeItem(payload)];
        this.#loadIndex(0);
        break;
      case 'enqueue':
        this.#enqueue(payload);
        break;
      case 'play':
      case 'pause':
        if (this.tiles || this.loaded) {
          this.userPaused = name === 'pause';
          if (!this.tiles) {
            this.phase = this.userPaused ? RECEIVER_PHASES.PAUSED : RECEIVER_PHASES.PLAYING;
          }
          this.onEvent({ type: name });
        }
        break;
      case 'seek':
        // The TV ignores a seek past the end too.
        if (this.loaded && (this.duration === null || payload._0 <= this.duration)) {
          this.position = payload._0;
          this.onEvent({ type: 'seek', position: this.position });
        }
        break;
      case 'stop':
        this.#closeMultiview();
        this.queue = [];
        this.currentIndex = -1;
        this.#unload();
        break;
      case 'next':
        if (this.currentIndex + 1 < this.queue.length) this.#loadIndex(this.currentIndex + 1);
        break;
      case 'retryCurrent':
        if (this.currentItem) this.#loadIndex(this.currentIndex);
        break;
      case 'removeCurrent':
        if (this.currentItem) this.#removeAt(this.currentIndex);
        break;
      case 'playItem': {
        const index = this.queue.findIndex((item) => sameId(item.id, payload._0));
        if (index >= 0 && index !== this.currentIndex) this.#loadIndex(index);
        break;
      }
      case 'removeItem': {
        const index = this.queue.findIndex((item) => sameId(item.id, payload._0));
        if (index >= 0) this.#removeAt(index);
        break;
      }
      case 'selectSubtitle': {
        const current = this.currentItem;
        const index = payload._0 ?? null;
        if (current && sameId(current.id, payload.itemID) && (index === null || index < current.subtitles.length)) {
          this.selectedSubtitle = index;
          this.captionMessage = null;
          this.onEvent({ type: 'selectSubtitle', index });
        }
        break;
      }
      case 'addView':
        this.#addView(payload);
        break;
      case 'removeView':
        this.#removeView(payload._0);
        break;
      case 'focusAudio':
        if (this.tile(payload._0)) this.#focusAudio(payload._0);
        break;
      case 'expandView':
        if (this.tile(payload._0)) {
          this.expandedTileID = this.tile(payload._0).id;
          this.onEvent({ type: 'layout' });
        }
        break;
      case 'retryView': {
        const tile = this.tile(payload._0);
        if (tile) {
          tile.phase = RECEIVER_PHASES.LOADING;
          tile.message = null;
          this.onEvent({ type: 'retryView', tile });
        }
        break;
      }
      case 'restoreGrid':
        this.expandedTileID = null;
        this.onEvent({ type: 'layout' });
        break;
      case 'exitMultiview':
        if (this.tiles) this.#leaveMultiview();
        break;
      case 'status':
        break;
    }

    return this.snapshot();
  }

  /** Records what the primary player is really doing. */
  observePrimary({ phase, position, duration, message }) {
    if (!this.loaded) return;
    this.position = position;
    this.duration = duration;
    this.message = message;
    this.phase = phase;
    const tile = this.tiles?.find((entry) => entry.isPrimary);
    if (tile) {
      tile.phase = phase;
      tile.message = message;
    }
  }

  observeTile(id, { phase, message }) {
    const tile = this.tile(id);
    if (!tile || tile.isPrimary) return;
    tile.phase = phase;
    tile.message = message;
  }

  /** Reported until the viewer chooses again. Playback problems take priority in the status. */
  captionFailed() {
    if (this.selectedSubtitle !== null) this.captionMessage = CAPTIONS_FAILED_MESSAGE;
  }

  /** Starts the next item once the current one has ended. Multiview holds the queue until it closes. */
  advanceIfEnded() {
    if (this.tiles || !this.loaded || this.phase !== RECEIVER_PHASES.ENDED) return false;
    if (this.currentIndex + 1 >= this.queue.length) return false;
    this.onEvent({ type: 'advance' });
    this.#loadIndex(this.currentIndex + 1);
    return true;
  }

  /** Removes private queue items and tiles. Returns how many queue items went. */
  removePrivateContent() {
    const playing = this.currentItem;
    const publicBefore = this.queue.slice(0, Math.max(0, this.currentIndex)).filter((item) => !item.isPrivate).length;
    const before = this.queue.length;
    const privateTiles = this.tiles?.filter((tile) => tile.isPrivate) ?? [];
    if (this.tiles) this.tiles = this.tiles.filter((tile) => !tile.isPrivate);
    for (const tile of privateTiles) {
      if (this.expandedTileID === tile.id) this.expandedTileID = null;
      this.onEvent({ type: 'removeView', tile });
    }

    this.queue = this.queue.filter((item) => !item.isPrivate);
    if (playing?.isPrivate) {
      // Continue with the item that followed the removed one, or the last one left.
      this.currentIndex = Math.min(publicBefore, this.queue.length - 1);
      this.#unload();
      if (this.tiles) this.loadDeferred = this.queue.length > 0;
      else if (this.queue.length > 0) this.#loadIndex(this.currentIndex);
    } else if (playing) {
      this.currentIndex = this.queue.indexOf(playing);
    }

    if (privateTiles.length > 0) {
      this.notice = null;
      if (this.tiles.every((tile) => tile.isPrimary)) this.#leaveMultiview();
      else if (!this.tiles.some((tile) => tile.hasAudio)) this.#focusAudio(this.tiles[0].id);
    }
    return before - this.queue.length;
  }

  #loadIndex(index) {
    this.currentIndex = index;
    this.loaded = true;
    this.loadDeferred = false;
    this.userPaused = false;
    this.phase = RECEIVER_PHASES.LOADING;
    this.position = 0;
    this.duration = null;
    this.message = null;
    this.selectedSubtitle = this.currentItem.subtitles.length > 0 ? 0 : null;
    this.captionMessage = null;
    this.onEvent({ type: 'load', item: this.currentItem });
  }

  #unload() {
    this.loaded = false;
    this.loadDeferred = false;
    this.userPaused = false;
    this.phase = RECEIVER_PHASES.IDLE;
    this.position = 0;
    this.duration = null;
    this.message = null;
    this.selectedSubtitle = null;
    this.captionMessage = null;
    this.onEvent({ type: 'stop' });
  }

  #enqueue(payload) {
    // The address identifies a queued item, so a repeated enqueue is a no-op.
    if (this.queue.some((item) => item.url === payload._0)) return;
    if (this.queue.length >= MAX_QUEUE_ITEMS) return;
    this.queue.push(makeItem(payload));
    if (this.currentIndex < 0) this.currentIndex = 0;
    if (!this.loaded && !this.tiles) {
      const index = this.queue.length - 1;
      if (index !== this.currentIndex) this.onEvent({ type: 'advance' });
      this.#loadIndex(index);
    } else {
      this.advanceIfEnded();
    }
  }

  #removeAt(index) {
    const removingCurrent = index === this.currentIndex;
    this.queue.splice(index, 1);
    if (this.queue.length === 0) {
      this.currentIndex = -1;
      this.#unload();
    } else if (removingCurrent) {
      this.#loadIndex(Math.min(index, this.queue.length - 1));
    } else if (index < this.currentIndex) {
      this.currentIndex -= 1;
    }
  }

  #addView(payload) {
    // The playing video joins the grid as its first tile and keeps its item ID.
    const primary = !this.tiles && this.loaded ? this.currentItem : null;
    const existing = this.tiles ?? (primary ? [primary] : []);
    if (existing.some((tile) => tile.url === payload._0)) {
      this.notice = DUPLICATE_VIEW_NOTICE;
      return;
    }
    if (existing.length >= MULTIVIEW_LIMIT) {
      this.notice = VIEW_LIMIT_NOTICE;
      return;
    }
    this.notice = null;
    if (!this.tiles) {
      this.tiles = [];
      if (primary) {
        this.tiles.push({
          id: primary.id,
          url: primary.url,
          title: primary.title,
          isPrivate: primary.isPrivate,
          isPrimary: true,
          phase: this.phase,
          message: this.message,
          hasAudio: true,
        });
      }
      // A video the viewer had already paused stays paused, and so do the streams added to it.
      this.userPaused = primary !== null && this.phase === RECEIVER_PHASES.PAUSED;
    }
    const tile = {
      id: generateId(),
      url: payload._0,
      title: payload.title,
      isPrivate: Boolean(payload.isPrivate),
      isPrimary: false,
      phase: RECEIVER_PHASES.LOADING,
      message: null,
      hasAudio: this.tiles.length === 0,
    };
    this.tiles.push(tile);
    this.onEvent({ type: 'addView', tile });
  }

  #removeView(id) {
    const tile = this.tile(id);
    if (!tile) return;
    this.tiles = this.tiles.filter((entry) => entry !== tile);
    this.notice = null;
    if (this.expandedTileID === tile.id) this.expandedTileID = null;
    this.onEvent({ type: 'removeView', tile });
    if (tile.isPrimary) this.#unload();
    if (this.tiles.length === 0) this.#leaveMultiview();
    else if (tile.hasAudio) this.#focusAudio(this.tiles[0].id);
  }

  #focusAudio(id) {
    for (const tile of this.tiles) tile.hasAudio = sameId(tile.id, id);
    this.onEvent({ type: 'focusAudio' });
  }

  /** Drops every tile. The caller decides what the primary player does next. */
  #closeMultiview() {
    this.notice = null;
    if (!this.tiles) return;
    const closing = this.tiles;
    this.tiles = null;
    this.expandedTileID = null;
    for (const tile of closing) {
      if (!tile.isPrimary) this.onEvent({ type: 'removeView', tile });
    }
  }

  /** Returns to the queue's own video, which kept its place while the grid was open. */
  #leaveMultiview() {
    const wasPaused = this.userPaused;
    this.#closeMultiview();
    this.onEvent({ type: 'exitMultiview' });
    if (this.loadDeferred) this.#loadIndex(this.currentIndex);
    else if (!this.loaded) this.userPaused = false;
    else if (this.phase === RECEIVER_PHASES.ENDED) this.advanceIfEnded(); // `play` would start it over.
    else if (!wasPaused) this.onEvent({ type: 'play' });
  }

  /** `redact` hides private titles and captions, for a controller that does not own the session. */
  snapshot({ redact = false } = {}) {
    const titleOf = (entry) => (redact && entry.isPrivate ? REDACTED_TITLE : entry.title);
    const count = this.queue.length;
    const current = Math.max(0, this.currentIndex);
    const start = Math.max(0, Math.min(current - Math.floor(QUEUE_WINDOW_LIMIT / 2), count - QUEUE_WINDOW_LIMIT));
    const end = Math.min(count, start + QUEUE_WINDOW_LIMIT);
    const item = this.currentItem;
    const status = {
      phase: this.tiles ? RECEIVER_PHASES.MULTIVIEW : this.phase,
      position: this.position,
      queueCount: count,
      // Reported even when idle: the phone offers Multiview only to a receiver that states its limit.
      multiviewLimit: MULTIVIEW_LIMIT,
      queue: {
        firstIndex: start,
        items: this.queue.slice(start, end).map((entry) => ({ id: entry.id, title: shortenTitle(titleOf(entry)) })),
      },
    };

    if (this.duration !== null && !this.tiles) status.duration = this.duration;
    // A controller that may not see private captions is not told about them either.
    const captionMessage = redact && item?.isPrivate ? null : this.captionMessage;
    const message = this.notice ?? (this.tiles ? null : this.message ?? captionMessage);
    if (message) status.message = message;
    if (item) {
      status.currentTitle = titleOf(item);
      status.currentID = item.id;
      if (item.subtitles.length > 0 && !(redact && item.isPrivate)) {
        status.subtitles = item.subtitles.map(({ label, language }) => ({ label, language }));
        if (this.selectedSubtitle !== null) status.selectedSubtitle = this.selectedSubtitle;
      }
    }
    if (this.tiles) {
      // Tile URLs stay on the receiver. They can be signed, and controllers only need the ID.
      status.tiles = this.tiles.map((tile) => ({
        id: tile.id,
        title: titleOf(tile),
        phase: tile.phase,
        message: tile.message,
        hasAudio: tile.hasAudio,
      }));
      if (this.expandedTileID) status.expandedTileID = this.expandedTileID;
    }

    return status;
  }
}
