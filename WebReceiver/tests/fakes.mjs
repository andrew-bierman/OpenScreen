/** Minimal stand-ins for the browser objects the receiver drives. */
export class FakeVideo extends EventTarget {
  src = '';
  muted = false;
  paused = true;
  ended = false;
  readyState = 0;
  currentTime = 0;
  duration = NaN;
  error = null;
  /** Set to reject audible playback, as a browser does before any gesture. */
  blocksSound = false;

  removeAttribute(name) {
    if (name === 'src') this.src = '';
  }

  load() {
    this.readyState = 0;
    this.currentTime = 0;
    this.duration = NaN;
    this.ended = false;
    this.error = null;
  }

  async play() {
    if (this.blocksSound && !this.muted) {
      throw Object.assign(new Error('blocked'), { name: 'NotAllowedError' });
    }
    this.paused = false;
  }

  pause() {
    this.paused = true;
  }

  emit(type) {
    this.dispatchEvent(new Event(type));
  }

  ready(duration = 60) {
    this.duration = duration;
    this.readyState = 4;
    this.emit('loadedmetadata');
    this.emit('playing');
  }

  finish() {
    this.currentTime = this.duration;
    this.ended = true;
    this.paused = true;
    this.emit('ended');
  }

  fail(code) {
    this.error = { code };
    this.emit('error');
  }
}

export class FakeView {
  primaryVideo = new FakeVideo();
  tiles = new Map();
  removed = [];
  subtitles = [];
  selectedSubtitle = null;

  createTile(tile) {
    const video = new FakeVideo();
    this.tiles.set(tile.id, video);
    return video;
  }

  removeTile(id) {
    this.tiles.delete(id);
    this.removed.push(id);
  }

  showSubtitles(subtitles, index) {
    this.subtitles = subtitles;
    this.selectedSubtitle = index;
  }

  selectSubtitle(index) {
    this.selectedSubtitle = index;
  }

  render() {}
}

export function fakeHls() {
  const instances = [];
  class Hls {
    static Events = { ERROR: 'hlsError' };
    static isSupported() {
      return true;
    }
    destroyed = false;
    handlers = new Map();
    constructor() {
      instances.push(this);
    }
    on(name, handler) {
      this.handlers.set(name, handler);
    }
    loadSource(url) {
      this.url = url;
    }
    attachMedia() {}
    destroy() {
      this.destroyed = true;
    }
    fatal() {
      this.handlers.get('hlsError')('hlsError', { fatal: true });
    }
  }
  return { Hls, instances };
}

export class FakeSocket extends EventTarget {
  sent = [];
  closed = false;

  send(text) {
    this.sent.push(JSON.parse(text));
  }

  close() {
    this.closed = true;
  }

  open() {
    this.dispatchEvent(new Event('open'));
  }

  receive(data) {
    this.dispatchEvent(new MessageEvent('message', { data: typeof data === 'string' ? data : JSON.stringify(data) }));
  }

  drop() {
    this.dispatchEvent(new Event('close'));
  }
}

/** Lets rejected `play()` promises settle. */
export const settle = () => new Promise((resolve) => setImmediate(resolve));
