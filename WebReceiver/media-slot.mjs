/**
 * One `<video>` element with the recovery a TV left alone in a room needs: bounded reloads after a fatal
 * error or a stall, and a muted fallback when the browser blocks audible autoplay.
 * The stall rules mirror Apps/SharedReceiver/StalledLoadRecovery.swift.
 */
import { RECEIVER_PHASES } from './protocol.mjs';

export const SOURCE_FAILED_MESSAGE =
  'The receiver could not open this source. Refresh the source on your phone or retry.';
export const SOUND_BLOCKED_MESSAGE = 'The browser blocked sound. Click or press a key on the receiver to turn it on.';

const MAX_RELOADS = 2;
const LOAD_TIMEOUTS_MS = [10_000, 20_000];
const STALL_TIMEOUT_MS = 10_000;
const ERROR_RETRY_MS = [1_000, 3_000];
const PROGRESS_SECONDS = 0.05;

// HTMLMediaElement.readyState and MediaError.code values, named here because Node has no DOM.
const HAVE_METADATA = 1;
const HAVE_FUTURE_DATA = 3;
const MEDIA_ERR_NETWORK = 2;

const OBSERVED_EVENTS = [
  'loadedmetadata',
  'canplay',
  'playing',
  'waiting',
  'pause',
  'seeked',
  'ended',
  'timeupdate',
  'durationchange',
];

export function isHlsUrl(url) {
  return /\.m3u8(?:$|[?#&;/])/i.test(url);
}

export class MediaSlot {
  #video;
  #getHls;
  #onChange;
  #clock;
  #hls = null;
  #url = null;
  #failed = false;
  #wantsPlay = false;
  #muted = false;
  #soundBlocked = false;
  #reloads = 0;
  #resumeAt = 0;
  #lastTime = 0;
  #lastProgress = 0;
  #retryAt = null;
  // Outdated callbacks from an earlier source compare against this and stop.
  #generation = 0;

  /** `clock` is `() => milliseconds`; call `tick()` about once a second to drive recovery. */
  constructor(video, { getHls = () => globalThis.Hls, onChange = () => {}, clock = () => performance.now() } = {}) {
    this.#video = video;
    this.#getHls = getHls;
    this.#onChange = onChange;
    this.#clock = clock;
    for (const type of OBSERVED_EVENTS) video.addEventListener(type, () => this.#changed());
    video.addEventListener('loadedmetadata', () => this.#restorePosition());
    video.addEventListener('error', () => this.#elementFailed());
  }

  get video() {
    return this.#video;
  }

  load(url) {
    this.#reloads = 0;
    this.#resumeAt = 0;
    this.#wantsPlay = true;
    this.#open(url);
  }

  unload() {
    this.#generation += 1;
    this.#url = null;
    this.#failed = false;
    this.#wantsPlay = false;
    this.#retryAt = null;
    this.#detach();
  }

  play() {
    this.#wantsPlay = true;
    this.#lastProgress = this.#clock();
    this.#start();
  }

  pause() {
    this.#wantsPlay = false;
    this.#video.pause();
  }

  seek(seconds) {
    this.#resumeAt = seconds;
    this.#lastProgress = this.#clock();
    if (this.#video.readyState >= HAVE_METADATA) this.#restorePosition();
  }

  setMuted(muted) {
    const nextVideoMuted = muted || this.#soundBlocked;
    if (this.#muted === muted && this.#video.muted === nextVideoMuted) return;
    this.#muted = muted;
    this.#video.muted = nextVideoMuted;
    // Browsers pause a video that is unmuted without a gesture. Playing again falls back to muted playback.
    if (!this.#video.muted && this.#wantsPlay && this.#url !== null && !this.#video.ended) this.#start();
  }

  /** Call from a user gesture, the only time a browser lets blocked sound start. */
  unblockSound() {
    if (!this.#soundBlocked) return;
    this.#soundBlocked = false;
    this.#video.muted = this.#muted;
    if (this.#wantsPlay) this.#start();
    this.#onChange();
  }

  observe() {
    const video = this.#video;
    const position = Number.isFinite(video.currentTime) ? video.currentTime : 0;
    const duration = Number.isFinite(video.duration) && video.duration > 0 ? video.duration : null;
    const message = this.#soundBlocked && !this.#muted ? SOUND_BLOCKED_MESSAGE : null;
    if (this.#url === null) return { phase: RECEIVER_PHASES.IDLE, position: 0, duration: null, message: null };
    if (this.#failed) {
      return { phase: RECEIVER_PHASES.FAILED, position: 0, duration: null, message: SOURCE_FAILED_MESSAGE };
    }
    let phase;
    if (video.readyState < HAVE_METADATA || this.#retryAt !== null) phase = RECEIVER_PHASES.LOADING;
    else if (video.ended) phase = RECEIVER_PHASES.ENDED;
    else if (video.paused) phase = RECEIVER_PHASES.PAUSED;
    else if (video.readyState < HAVE_FUTURE_DATA) phase = RECEIVER_PHASES.BUFFERING;
    else phase = RECEIVER_PHASES.PLAYING;
    return { phase, position, duration, message };
  }

  tick() {
    if (this.#url === null || this.#failed) return;
    const now = this.#clock();
    if (this.#retryAt !== null) {
      if (now >= this.#retryAt) this.#open(this.#url);
      return;
    }
    const video = this.#video;
    if (video.readyState < HAVE_METADATA) {
      const timeout = LOAD_TIMEOUTS_MS[Math.min(this.#reloads, LOAD_TIMEOUTS_MS.length - 1)];
      if (now - this.#lastProgress >= timeout) this.#reload();
      return;
    }
    if (Math.abs(video.currentTime - this.#lastTime) > PROGRESS_SECONDS) {
      // Reaching the restored position is not progress. Only playing past it earns a new reload budget.
      if (!video.paused && video.readyState >= HAVE_FUTURE_DATA && !video.seeking) this.#reloads = 0;
      this.#lastTime = video.currentTime;
      this.#lastProgress = now;
    } else if (video.paused || video.ended) {
      this.#lastProgress = now;
    } else if (now - this.#lastProgress >= STALL_TIMEOUT_MS) {
      this.#reload();
    }
  }

  #open(url) {
    this.#generation += 1;
    this.#detach();
    this.#url = url;
    this.#failed = false;
    this.#retryAt = null;
    this.#lastTime = this.#resumeAt;
    this.#lastProgress = this.#clock();
    this.#video.muted = this.#muted || this.#soundBlocked;

    const Hls = this.#getHls();
    if (isHlsUrl(url) && Hls?.isSupported()) {
      const hls = new Hls({ enableWorker: true, liveDurationInfinity: true });
      this.#hls = hls;
      hls.on(Hls.Events.ERROR, (_event, data) => {
        if (data.fatal && this.#hls === hls) this.#retryOrFail();
      });
      hls.loadSource(url);
      hls.attachMedia(this.#video);
    } else {
      this.#video.src = url;
    }
    if (this.#wantsPlay) this.#start();
    this.#onChange();
  }

  #detach() {
    this.#hls?.destroy();
    this.#hls = null;
    this.#video.pause();
    this.#video.removeAttribute('src');
    this.#video.load();
  }

  async #start() {
    const generation = this.#generation;
    try {
      await this.#video.play();
    } catch (error) {
      // AbortError only means a newer load or pause replaced this request.
      if (error?.name !== 'NotAllowedError' || generation !== this.#generation || !this.#wantsPlay) return;
      if (this.#video.muted) return;
      this.#soundBlocked = true;
      this.#video.muted = true;
      this.#onChange();
      this.#video.play().catch(() => {});
    }
  }

  #restorePosition() {
    const { duration } = this.#video;
    // A live stream has no fixed position to return to.
    if (this.#resumeAt > 0 && Number.isFinite(duration) && this.#resumeAt <= duration) {
      this.#video.currentTime = this.#resumeAt;
      this.#lastTime = this.#resumeAt;
    }
    this.#resumeAt = 0;
  }

  #elementFailed() {
    // hls.js reports its own failures. Clearing `src` also raises an error, for no source.
    if (this.#hls || this.#url === null || this.#retryAt !== null || !this.#video.error) return;
    if (this.#video.error.code === MEDIA_ERR_NETWORK) this.#retryOrFail();
    else this.#fail();
  }

  #retryOrFail() {
    if (this.#reloads >= MAX_RELOADS) {
      this.#fail();
      return;
    }
    this.#rememberPosition();
    this.#retryAt = this.#clock() + ERROR_RETRY_MS[this.#reloads];
    this.#reloads += 1;
    // Stop the broken source now, so it cannot report the same failure again while waiting.
    this.#generation += 1;
    this.#detach();
    this.#onChange();
  }

  /** A slow but working source is left alone once the budget is spent. */
  #reload() {
    if (this.#reloads >= MAX_RELOADS) return;
    this.#reloads += 1;
    this.#rememberPosition();
    this.#open(this.#url);
  }

  #rememberPosition() {
    if (this.#video.currentTime > 0) this.#resumeAt = this.#video.currentTime;
  }

  #fail() {
    this.#failed = true;
    this.#generation += 1;
    this.#detach();
    this.#onChange();
  }

  #changed() {
    if (this.#url !== null) this.#onChange();
  }
}
