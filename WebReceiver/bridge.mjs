/** WebSocket link to a sender bridge. Reconnects by itself and pushes status as it changes. */
import { WIRE_MAX_BYTES, encodePacketText, fitsUtf8Bytes, validateCommand } from './protocol.mjs';
import { isValidIdentifier, parseSessionCommand } from './session.mjs';

/** Stands for the one sender behind a bridge that does not name its controllers. */
export const UNNAMED_CONTROLLER = 'bridge';

const RECONNECT_BASE_MS = 1_000;
const RECONNECT_MAX_MS = 30_000;
const STABLE_AFTER_MS = 10_000;
/** The Apple TV receiver also reports once a second. */
const POSITION_INTERVAL_MS = 1_000;

/** Everything except the playhead. A change here is worth sending at once. */
function discreteState(status) {
  return JSON.stringify({ ...status, position: 0 });
}

export function isBridgeUrl(value) {
  if (typeof value !== 'string') return false;
  try {
    const { protocol } = new URL(value);
    return protocol === 'ws:' || protocol === 'wss:';
  } catch {
    return false;
  }
}

export class ReceiverBridge {
  #url;
  #capabilities;
  #execute;
  #getStatus;
  #onDisconnect;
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
  /** What the player reported while a reply was being prepared. */
  #heldStatus = null;
  /** Controllers heard from on this link. Each gets its own view of the status. */
  #controllers = new Set();

  /**
   * `execute(command, controllerID, metadata)` returns the `sessionResponse`, and `getStatus(controllerID)` the
   * status as that controller may see it. A null controller sees no private titles.
   */
  constructor(url, {
    capabilities,
    execute,
    getStatus,
    onDisconnect = () => {},
    createSocket = (target) => new WebSocket(target),
    setTimeout = globalThis.setTimeout.bind(globalThis),
    clearTimeout = globalThis.clearTimeout.bind(globalThis),
    clock = () => performance.now(),
    random = Math.random,
  }) {
    this.#url = url;
    this.#capabilities = capabilities;
    this.#execute = execute;
    this.#getStatus = getStatus;
    this.#onDisconnect = onDisconnect;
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
      const status = this.#getStatus(null);
      this.#openedAt = this.#clock();
      // What the previous link last carried says nothing about what this one has shown.
      this.#lastState = null;
      this.#send({ capabilities: this.#capabilities, status });
    });
    socket.addEventListener('message', (event) => {
      if (this.#socket === socket) this.#receive(event.data);
    });
    socket.addEventListener('close', () => {
      if (this.#socket !== socket) return;
      this.#scheduleReconnect();
      const controllers = [...this.#controllers];
      this.#controllers.clear();
      for (const controllerID of controllers) this.#onDisconnect(controllerID);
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
  publish(status, skipped = null) {
    if (this.#openedAt === null) return;
    if (this.#replying) {
      this.#heldStatus = status;
      return;
    }
    const nextState = discreteState(status);
    const unchanged = nextState === this.#lastState;
    if (unchanged && status.position === this.#lastSent.position) return;
    if (unchanged && this.#clock() - this.#lastSentAt < POSITION_INTERVAL_MS) return;
    this.#broadcast(status, skipped, nextState);
  }

  #receive(data) {
    if (typeof data !== 'string' || !fitsUtf8Bytes(data, WIRE_MAX_BYTES)) return;
    let packet;
    try {
      packet = JSON.parse(data);
    } catch {
      return;
    }
    if (!packet || typeof packet !== 'object') return;
    const controllerID = packet.controllerID ?? UNNAMED_CONTROLLER;
    if (!isValidIdentifier(controllerID)) return;
    if (packet.disconnected === true) {
      if (this.#controllers.delete(controllerID)) this.#onDisconnect(controllerID);
      return;
    }
    if (!validateCommand(packet.command)) return;
    const metadata = packet.sessionCommand == null ? null : parseSessionCommand(packet.sessionCommand);
    if (packet.sessionCommand != null && metadata === null) return;

    this.#controllers.add(controllerID);
    this.#replying = true;
    let sessionResponse;
    try {
      sessionResponse = this.#execute(packet.command, controllerID, metadata);
    } finally {
      this.#replying = false;
    }
    // Every valid command gets a reply, even one that changed nothing.
    this.#send({ status: this.#getStatus(controllerID), sessionResponse }, controllerID);
    const changed = this.#heldStatus;
    this.#heldStatus = null;
    if (changed) this.publish(changed, controllerID);
  }

  /** Sends every controller on this link its own view, except `skipped`, which already has one. */
  #broadcast(status, skipped, nextState) {
    this.#lastState = nextState;
    this.#lastSent = status;
    this.#lastSentAt = this.#clock();
    if (this.#controllers.size === 0) this.#send({ status: this.#getStatus(null) });
    for (const controllerID of this.#controllers) {
      if (controllerID !== skipped) this.#send({ status: this.#getStatus(controllerID) }, controllerID);
    }
  }

  #send(packet, controllerID = null) {
    const named = controllerID !== null && controllerID !== UNNAMED_CONTROLLER;
    this.#socket.send(encodePacketText(named ? { ...packet, controllerID } : packet));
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
