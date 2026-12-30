/** WebSocket link to a sender bridge. Reconnects by itself and pushes status as it changes. */
import { WIRE_MAX_BYTES, encodePacket, utf8ByteLength, validateCommand } from './protocol.mjs';

const RECONNECT_BASE_MS = 1_000;
const RECONNECT_MAX_MS = 30_000;
const STABLE_AFTER_MS = 10_000;
/** The Apple TV receiver also reports once a second. */
const POSITION_INTERVAL_MS = 1_000;

const textDecoder = new TextDecoder();

/** Everything except the playhead. A change here is worth sending at once. */
function discreteState(status) {
  return JSON.stringify({ ...status, position: 0 });
}

export function isBridgeUrl(value) {
  try {
    return ['ws:', 'wss:'].includes(new URL(value).protocol);
  } catch {
    return false;
  }
}

export class ReceiverBridge {
  #url;
  #capabilities;
  #dispatch;
  #getStatus;
  #createSocket;
  #setTimeout;
  #clearTimeout;
  #clock;
  #random;
  #socket = null;
  #timer = null;
  #failures = 0;
  #openedAt = null;
  #lastState = null;
  #lastSent = null;
  #lastSentAt = 0;
  #closed = false;
  #replying = false;

  constructor(url, {
    capabilities,
    dispatch,
    getStatus,
    createSocket = (target) => new WebSocket(target),
    setTimeout = globalThis.setTimeout.bind(globalThis),
    clearTimeout = globalThis.clearTimeout.bind(globalThis),
    clock = () => performance.now(),
    random = Math.random,
  }) {
    this.#url = url;
    this.#capabilities = capabilities;
    this.#dispatch = dispatch;
    this.#getStatus = getStatus;
    this.#createSocket = createSocket;
    this.#setTimeout = setTimeout;
    this.#clearTimeout = clearTimeout;
    this.#clock = clock;
    this.#random = random;
  }

  connect() {
    if (this.#closed || this.#socket) return;
    this.#clearTimeout(this.#timer);
    this.#timer = null;
    const socket = this.#createSocket(this.#url);
    this.#socket = socket;
    this.#openedAt = null;
    socket.addEventListener('open', () => {
      if (this.#socket !== socket) return;
      // Playback carries on while the link is down, so a new link starts with the present state.
      const status = this.#getStatus();
      this.#openedAt = this.#clock();
      this.#sendStatus(status, { capabilities: this.#capabilities });
    });
    socket.addEventListener('message', (event) => {
      if (this.#socket === socket) this.#receive(event.data);
    });
    socket.addEventListener('close', () => {
      if (this.#socket === socket) this.#scheduleReconnect();
    });
  }

  /** Skips the rest of the backoff, for example when the network returns. */
  reconnectNow() {
    this.connect();
  }

  close() {
    this.#closed = true;
    this.#clearTimeout(this.#timer);
    const socket = this.#socket;
    this.#socket = null;
    socket?.close();
  }

  /** Sends state changes at once and playhead movement at most once a second. */
  publish(status) {
    if (this.#openedAt === null || this.#replying) return;
    const unchanged = discreteState(status) === this.#lastState;
    if (unchanged && status.position === this.#lastSent.position) return;
    if (unchanged && this.#clock() - this.#lastSentAt < POSITION_INTERVAL_MS) return;
    this.#sendStatus(status);
  }

  #receive(data) {
    if (typeof data !== 'string' || utf8ByteLength(data) > WIRE_MAX_BYTES) return;
    let packet;
    try {
      packet = JSON.parse(data);
    } catch {
      return;
    }
    if (!packet || typeof packet !== 'object' || !validateCommand(packet.command)) return;
    // Every valid command gets a reply, even one that changed nothing.
    this.#replying = true;
    let status;
    try {
      status = this.#dispatch(packet.command);
    } finally {
      this.#replying = false;
    }
    this.#sendStatus(status);
  }

  #sendStatus(status, extra = {}) {
    this.#lastState = discreteState(status);
    this.#lastSent = status;
    this.#lastSentAt = this.#clock();
    this.#socket.send(textDecoder.decode(encodePacket({ ...extra, status })));
  }

  #scheduleReconnect() {
    // A link that drops right after opening still counts as failing, or it would be retried in a tight loop.
    const wasStable = this.#openedAt !== null && this.#clock() - this.#openedAt >= STABLE_AFTER_MS;
    this.#failures = wasStable ? 0 : this.#failures + 1;
    this.#socket = null;
    this.#openedAt = null;
    const ceiling = Math.min(RECONNECT_MAX_MS, RECONNECT_BASE_MS * 2 ** Math.max(0, this.#failures - 1));
    const delay = ceiling / 2 + (ceiling / 2) * this.#random();
    this.#timer = this.#setTimeout(() => this.connect(), delay);
  }
}
