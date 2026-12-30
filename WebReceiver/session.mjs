/**
 * Receiver side of session reconciliation: who owns playback, which revision the queue is at, and which
 * operations have already run. Mirrors ReceiverSessionAuthority in Sources/CastCore/SessionReconciliation.swift
 * and `executeSessionCommand` in Apps/tvOS/ReceiverHost+Commands.swift.
 */
import { MAX_QUEUE_ITEMS, utf8ByteLength, validateCommand } from './protocol.mjs';
import { HELD_DURING_MULTIVIEW, generateId, sameId } from './state-machine.mjs';

const MAX_IDENTIFIER_BYTES = 256;
const MAX_RECORDED_OPERATIONS = 512;
/** Swift's JSONEncoder writes a Date as seconds since 2001-01-01 UTC. */
const APPLE_EPOCH_MS = Date.UTC(2001, 0, 1);

export function isValidIdentifier(value) {
  return typeof value === 'string' && value.length > 0 && utf8ByteLength(value) <= MAX_IDENTIFIER_BYTES;
}

/** Reads `sessionCommand`. Returns null when its shape is wrong, which makes the whole packet unreadable. */
export function parseSessionCommand(wire) {
  const sessionID = wire?.sessionID?.rawValue;
  const operationID = wire?.operationID?.rawValue;
  const expectedRevision = wire?.expectedRevision?.value ?? null;
  if (typeof sessionID !== 'string' || typeof operationID !== 'string') return null;
  if (typeof wire.takeover !== 'boolean') return null;
  if (wire.expectedRevision != null && !(Number.isSafeInteger(expectedRevision) && expectedRevision >= 0)) return null;
  return { sessionID, operationID, expectedRevision, takeover: wire.takeover };
}

/** What the authority does with a command it has admitted: `invalid`, `unchanged` or `changes`. */
export function commandEffect(machine, command) {
  const [name, payload] = Object.entries(command)[0];
  const changesIf = (condition) => (condition ? 'changes' : 'unchanged');
  const indexOf = (id) => machine.queue.findIndex((item) => sameId(item.id, id));
  switch (name) {
    case 'enqueue':
      if (machine.queue.some((item) => item.url === payload._0)) return 'unchanged';
      return machine.queue.length < MAX_QUEUE_ITEMS ? 'changes' : 'invalid';
    case 'play':
    case 'pause':
    case 'retryCurrent':
    case 'removeCurrent':
      return changesIf(machine.currentItem !== null);
    case 'next':
      return changesIf(machine.currentIndex + 1 < machine.queue.length);
    case 'playItem': {
      const index = indexOf(payload._0);
      return changesIf(index >= 0 && index !== machine.currentIndex);
    }
    case 'removeItem':
      return changesIf(indexOf(payload._0) >= 0);
    case 'selectSubtitle': {
      const current = machine.currentItem;
      if (!current || !sameId(current.id, payload.itemID)) return 'unchanged';
      return payload._0 == null || payload._0 < current.subtitles.length ? 'changes' : 'invalid';
    }
    default:
      return 'changes';
  }
}

const identifier = (rawValue) => ({ rawValue });
const rejected = (reason) => ({ rejected: { _0: reason } });

export class ReceiverSession {
  #player;
  #now;
  #lastTimestamp = 0;
  // A Set keeps insertion order, so the first entry is always the oldest.
  #processed = new Set();

  /** `player` provides `machine`, `dispatch(command)` and `removePrivateContent()`. */
  constructor(player, { sessionID = generateId(), now = Date.now } = {}) {
    this.#player = player;
    this.#now = now;
    this.sessionID = sessionID;
    this.revision = 0;
    this.ownerID = null;
  }

  /**
   * Runs a command for an authenticated controller and returns the `sessionResponse` to send back.
   * `metadata` comes from `parseSessionCommand`, or is null for a sender without session support.
   */
  execute(command, controllerID, metadata = null) {
    const target = metadata?.sessionID ?? this.sessionID;
    const operationID = metadata?.operationID ?? generateId();
    let expectedRevision = metadata?.expectedRevision ?? null;
    const respond = (outcome, acknowledged = operationID) => this.#response(outcome, acknowledged);

    if (!validateCommand(command)) return respond(rejected({ invalidCommand: {} }));

    if (metadata?.takeover) {
      const takeoverID = `takeover:${operationID}`;
      const outcome = this.#takeOver(controllerID, target, takeoverID);
      if (!('applied' in outcome)) return respond(outcome, takeoverID);
      expectedRevision = null;
    }

    if (![target, controllerID, operationID].every(isValidIdentifier)) {
      return respond(rejected({ invalidCommand: {} }));
    }
    if (target !== this.sessionID) return respond(this.#sessionMismatch(target));

    const [name] = Object.keys(command);
    const held = this.#player.machine.tiles !== null && HELD_DURING_MULTIVIEW.has(name);
    // Reading status needs no ownership, and a held command changes nothing worth remembering.
    if (name === 'status') return respond({ applied: {} });
    const key = JSON.stringify([controllerID, operationID]);
    if (!held && this.#processed.has(key)) return respond({ duplicate: {} });

    if (this.ownerID !== null && this.ownerID !== controllerID) {
      return respond(rejected({
        controllerConflict: {
          activeController: identifier(this.ownerID),
          requestingController: identifier(controllerID),
        },
      }));
    }
    if (expectedRevision !== null && expectedRevision !== this.revision) {
      return respond(rejected({
        staleRevision: { current: { value: this.revision }, expected: { value: expectedRevision } },
      }));
    }
    if (held) return respond({ applied: {} });

    const effect = commandEffect(this.#player.machine, command);
    if (effect === 'invalid') return respond(rejected({ invalidCommand: {} }));
    this.ownerID ??= controllerID;
    if (effect === 'changes') this.advanceRevision();
    this.#record(key);
    // This can also start the next video, which moves the revision again before the reply is built.
    this.#player.dispatch(command);
    return respond({ applied: {} });
  }

  /** A command from the receiver itself. It never claims the session. */
  executeLocal(command) {
    if (!validateCommand(command)) throw new Error('Invalid ReceiverCommand');
    const { machine } = this.#player;
    const [name] = Object.keys(command);
    const held = machine.tiles !== null && HELD_DURING_MULTIVIEW.has(name);
    if (!held && name !== 'status' && commandEffect(machine, command) === 'changes') this.advanceRevision();
    return this.#player.dispatch(command);
  }

  /** The queue moved, so commands prepared against the previous revision are stale. */
  advanceRevision() {
    this.revision += 1;
  }

  /** Frees the session when its owner leaves. Private content goes with the owner, or if nobody owns it. */
  controllerDisconnected(controllerID) {
    if (this.ownerID !== null && this.ownerID !== controllerID) return;
    if (this.ownerID !== null) {
      this.ownerID = null;
      this.advanceRevision();
    }
    this.#removePrivateContent();
  }

  #takeOver(controllerID, target, operationID) {
    if (![target, controllerID, operationID].every(isValidIdentifier)) return rejected({ invalidCommand: {} });
    if (target !== this.sessionID) return this.#sessionMismatch(target);
    const key = JSON.stringify([controllerID, operationID]);
    if (this.#processed.has(key)) return { duplicate: {} };
    const previousOwner = this.ownerID;
    this.ownerID = controllerID;
    this.advanceRevision();
    this.#record(key);
    if (previousOwner !== controllerID) this.#removePrivateContent();
    return { applied: {} };
  }

  #removePrivateContent() {
    if (this.#player.removePrivateContent() > 0) this.advanceRevision();
  }

  #sessionMismatch(received) {
    return rejected({ sessionMismatch: { expected: identifier(this.sessionID), received: identifier(received) } });
  }

  #record(key) {
    this.#processed.add(key);
    if (this.#processed.size > MAX_RECORDED_OPERATIONS) {
      this.#processed.delete(this.#processed.values().next().value);
    }
  }

  #response(outcome, operationID) {
    // A phone drops a reply older than the last one at the same revision, so a clock correction must not go back.
    this.#lastTimestamp = Math.max(this.#lastTimestamp, this.#now());
    const response = {
      sessionID: identifier(this.sessionID),
      revision: { value: this.revision },
      acknowledgedOperationID: identifier(operationID),
      updatedAt: (this.#lastTimestamp - APPLE_EPOCH_MS) / 1_000,
      outcome,
    };
    if (this.ownerID !== null) response.activeControllerID = identifier(this.ownerID);
    return response;
  }
}
