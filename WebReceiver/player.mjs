/** Connects ReceiverStateMachine to real media elements and reports what they are actually doing. */
import { MediaSlot } from './media-slot.mjs';
import { ReceiverStateMachine } from './state-machine.mjs';

/**
 * `view` owns the page: `primaryVideo`, `createTile(tile) -> video`, `removeTile(id)`,
 * `showSubtitles(subtitles, selectedIndex)`, `selectSubtitle(index)` and `render(status, tiles)`.
 */
export class ReceiverPlayer {
  #view;
  #slotOptions;
  #onStatus;
  #onAdvance;
  #primary;
  #tileSlots = new Map();
  #applying = false;

  constructor(view, { onStatus = () => {}, onAdvance = () => {}, ...slotOptions } = {}) {
    this.#view = view;
    this.#slotOptions = slotOptions;
    this.#onStatus = onStatus;
    this.#onAdvance = onAdvance;
    this.machine = new ReceiverStateMachine((event) => this.#handle(event));
    this.#primary = this.#makeSlot(view.primaryVideo);
  }

  /** Applies a wire command and returns the resulting status. Throws on an invalid command. */
  dispatch(command) {
    this.#change(() => this.machine.apply(command));
    return this.refresh();
  }

  /** Removes private queue items and tiles. Returns how many queue items went. */
  removePrivateContent() {
    const removed = this.#change(() => this.machine.removePrivateContent());
    this.refresh();
    return removed;
  }

  /** Drives stall recovery. Call about once a second. */
  tick() {
    for (const slot of this.#slots()) slot.tick();
    this.refresh();
  }

  /** The chosen caption track could not be loaded. The video itself carries on. */
  reportCaptionFailure() {
    this.machine.captionFailed();
    this.refresh();
  }

  unblockSound() {
    for (const slot of this.#slots()) slot.unblockSound();
  }

  refresh() {
    if (this.#applying) return this.machine.snapshot();
    this.#observe();
    if (this.#change(() => this.machine.advanceIfEnded())) this.#observe();
    const status = this.machine.snapshot();
    this.#view.render(status, this.machine.tiles ?? []);
    this.#onStatus(status);
    return status;
  }

  /** Media elements report back while a change is under way. Those reports wait for the final state. */
  #change(action) {
    this.#applying = true;
    try {
      return action();
    } finally {
      this.#applying = false;
    }
  }

  #observe() {
    this.machine.observePrimary(this.#primary.observe());
    for (const [id, slot] of this.#tileSlots) this.machine.observeTile(id, slot.observe());
  }

  #slots() {
    return [this.#primary, ...this.#tileSlots.values()];
  }

  #makeSlot(video) {
    return new MediaSlot(video, { ...this.#slotOptions, onChange: () => this.refresh() });
  }

  #slotFor(tile) {
    return tile.isPrimary ? this.#primary : this.#tileSlots.get(tile.id);
  }

  #syncAudio() {
    for (const tile of this.machine.tiles ?? []) this.#slotFor(tile)?.setMuted(!tile.hasAudio);
  }

  #handle(event) {
    const { machine } = this;
    switch (event.type) {
      case 'advance':
        this.#onAdvance();
        break;
      case 'load':
        this.#view.showSubtitles(event.item.subtitles, machine.selectedSubtitle);
        this.#primary.setMuted(false);
        this.#primary.load(event.item.url);
        break;
      case 'stop':
        this.#view.showSubtitles([], null);
        this.#primary.unload();
        break;
      case 'play':
      case 'pause':
        if (machine.tiles) for (const tile of machine.tiles) this.#slotFor(tile)?.[event.type]();
        else this.#primary[event.type]();
        break;
      case 'seek':
        this.#primary.seek(event.position);
        break;
      case 'selectSubtitle':
        this.#view.selectSubtitle(event.index);
        break;
      case 'addView': {
        const slot = this.#makeSlot(this.#view.createTile(event.tile));
        this.#tileSlots.set(event.tile.id, slot);
        this.#syncAudio();
        slot.load(event.tile.url);
        // "Pause all" also covers a stream added afterwards.
        if (machine.userPaused) slot.pause();
        break;
      }
      case 'removeView':
        if (event.tile.isPrimary) break; // The `stop` event that follows unloads it.
        this.#tileSlots.get(event.tile.id)?.unload();
        this.#tileSlots.delete(event.tile.id);
        this.#view.removeTile(event.tile.id);
        break;
      case 'retryView':
        this.#slotFor(event.tile)?.load(event.tile.url);
        break;
      case 'focusAudio':
        this.#syncAudio();
        break;
      case 'exitMultiview':
        this.#primary.setMuted(false);
        break;
    }
  }
}
