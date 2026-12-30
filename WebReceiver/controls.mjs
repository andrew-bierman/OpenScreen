/**
 * Pure local keyboard & Multiview tile interaction mapping for the web receiver page.
 * Kept free of DOM access so it runs directly under `node --test`.
 */
import { RECEIVER_PHASES } from './protocol.mjs';
import { sameId } from './state-machine.mjs';

export const SKIP_SECONDS = 15;

const EDITABLE_TAGS = new Set(['INPUT', 'TEXTAREA', 'SELECT']);
const ACTIVE_PHASES = new Set([RECEIVER_PHASES.PLAYING, RECEIVER_PHASES.LOADING, RECEIVER_PHASES.BUFFERING]);

export function shouldIgnoreKeyEvent(event, status) {
  if (!event || event.defaultPrevented || event.metaKey || event.ctrlKey || event.altKey) return true;
  const target = event.target;
  if (target) {
    const tag = typeof target.tagName === 'string' ? target.tagName.toUpperCase() : '';
    if (EDITABLE_TAGS.has(tag) || target.isContentEditable) return true;
    // Native `<video controls>` handles Space itself in single-stream mode.
    if (tag === 'VIDEO' && event.key === ' ' && !(Array.isArray(status?.tiles) && status.tiles.length > 0)) {
      return true;
    }
  }
  return false;
}

/**
 * Maps a receiver keyboard press to a local `ReceiverCommand`, or `null` when it does not apply.
 */
export function commandForKey(key, status, { skipSeconds = SKIP_SECONDS } = {}) {
  if (typeof key !== 'string' || !status) return null;
  const tiles = Array.isArray(status.tiles) ? status.tiles : [];
  const inMultiview = tiles.length > 0;
  const isIdle = status.phase === RECEIVER_PHASES.IDLE && !inMultiview;

  if (key === ' ' || key === 'k' || key === 'K') {
    if (isIdle) return null;
    if (inMultiview) {
      const anyActive = tiles.some((tile) => ACTIVE_PHASES.has(tile.phase));
      return anyActive ? { pause: {} } : { play: {} };
    }
    return status.phase === RECEIVER_PHASES.PAUSED || status.phase === RECEIVER_PHASES.ENDED
      ? { play: {} }
      : { pause: {} };
  }

  if (key === 'ArrowLeft' || key === 'ArrowRight') {
    if (inMultiview || isIdle || !Number.isFinite(status.duration) || status.duration <= 0) return null;
    const position = Number.isFinite(status.position) && status.position > 0 ? status.position : 0;
    const delta = key === 'ArrowRight' ? skipSeconds : -skipSeconds;
    const target = Math.min(status.duration, Math.max(0, position + delta));
    return { seek: { _0: target } };
  }

  if (key === '1' || key === '2' || key === '3' || key === '4') {
    if (!inMultiview) return null;
    const tile = tiles[Number(key) - 1];
    return tile ? { focusAudio: { _0: tile.id } } : null;
  }

  if (key === 'a' || key === 'A') {
    if (tiles.length < 2) return null;
    const currentIndex = tiles.findIndex((tile) => tile.hasAudio);
    const nextIndex = currentIndex >= 0 ? (currentIndex + 1) % tiles.length : 0;
    return { focusAudio: { _0: tiles[nextIndex].id } };
  }

  if (key === 'Escape') {
    return inMultiview && status.expandedTileID ? { restoreGrid: {} } : null;
  }

  if (key === 'n' || key === 'N') {
    return !inMultiview && (status.queueCount ?? 0) > 1 ? { next: {} } : null;
  }

  return null;
}

/**
 * Maps a click or double-click on a Multiview tile card to a local `ReceiverCommand`.
 */
export function commandForTileInteraction(tileID, status, action = 'click') {
  if (!tileID || !Array.isArray(status?.tiles) || status.tiles.length === 0) return null;
  const tile = status.tiles.find((entry) => sameId(entry.id, tileID));
  if (!tile) return null;
  if (action === 'click') {
    return tile.hasAudio ? null : { focusAudio: { _0: tile.id } };
  }
  if (action === 'dblclick') {
    if (status.expandedTileID && sameId(status.expandedTileID, tile.id)) {
      return { restoreGrid: {} };
    }
    return { expandView: { _0: tile.id } };
  }
  return null;
}
