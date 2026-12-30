import test from 'node:test';
import assert from 'node:assert/strict';

import { SKIP_SECONDS, commandForKey, commandForTileInteraction, shouldIgnoreKeyEvent } from '../controls.mjs';

const singlePlaying = { phase: 'Playing', position: 30, duration: 120, queueCount: 2 };
const singlePaused = { phase: 'Paused', position: 30, duration: 120, queueCount: 1 };
const multiview = {
  phase: 'Multiview',
  position: 0,
  queueCount: 1,
  tiles: [
    { id: 'T1', title: 'Cam 1', phase: 'Playing', hasAudio: true },
    { id: 'T2', title: 'Cam 2', phase: 'Playing', hasAudio: false },
    { id: 'T3', title: 'Cam 3', phase: 'Paused', hasAudio: false },
  ],
};

test('keyboard play/pause toggles single stream and multiview without firing while idle', () => {
  assert.equal(commandForKey(' ', { phase: 'Idle', position: 0, queueCount: 0 }), null);
  assert.deepEqual(commandForKey(' ', singlePlaying), { pause: {} });
  assert.deepEqual(commandForKey('k', singlePaused), { play: {} });
  assert.deepEqual(commandForKey('K', { phase: 'Ended', position: 120, duration: 120, queueCount: 1 }), { play: {} });
  assert.deepEqual(commandForKey(' ', multiview), { pause: {} });
  const allPaused = { ...multiview, tiles: multiview.tiles.map((tile) => ({ ...tile, phase: 'Paused' })) };
  assert.deepEqual(commandForKey(' ', allPaused), { play: {} });
});

test('arrow keys seek single VOD streams within bounds and ignore live or multiview', () => {
  assert.deepEqual(commandForKey('ArrowRight', singlePlaying), { seek: { _0: 30 + SKIP_SECONDS } });
  assert.deepEqual(commandForKey('ArrowLeft', singlePlaying), { seek: { _0: 30 - SKIP_SECONDS } });
  assert.deepEqual(commandForKey('ArrowLeft', { ...singlePlaying, position: 5 }), { seek: { _0: 0 } });
  assert.deepEqual(commandForKey('ArrowRight', { ...singlePlaying, position: 115 }), { seek: { _0: 120 } });
  assert.equal(commandForKey('ArrowRight', { phase: 'Playing', position: 10, queueCount: 1 }), null);
  assert.equal(commandForKey('ArrowRight', multiview), null);
});

test('number keys, A, Escape, and N drive multiview audio/grid and queue advance', () => {
  assert.deepEqual(commandForKey('2', multiview), { focusAudio: { _0: 'T2' } });
  assert.equal(commandForKey('4', multiview), null);
  assert.equal(commandForKey('1', singlePlaying), null);

  assert.deepEqual(commandForKey('a', multiview), { focusAudio: { _0: 'T2' } });
  const lastAudio = {
    ...multiview,
    tiles: multiview.tiles.map((tile, idx) => ({ ...tile, hasAudio: idx === 2 })),
  };
  assert.deepEqual(commandForKey('A', lastAudio), { focusAudio: { _0: 'T1' } });
  assert.equal(commandForKey('a', { ...multiview, tiles: [multiview.tiles[0]] }), null);

  assert.equal(commandForKey('Escape', multiview), null);
  assert.deepEqual(commandForKey('Escape', { ...multiview, expandedTileID: 'T2' }), { restoreGrid: {} });

  assert.deepEqual(commandForKey('n', singlePlaying), { next: {} });
  assert.equal(commandForKey('N', singlePaused), null);
  assert.equal(commandForKey('n', multiview), null);
});

test('tile click focuses audio and double-click toggles expanded view', () => {
  assert.equal(commandForTileInteraction('T1', multiview, 'click'), null);
  assert.deepEqual(commandForTileInteraction('t2', multiview, 'click'), { focusAudio: { _0: 'T2' } });
  assert.deepEqual(commandForTileInteraction('T2', multiview, 'dblclick'), { expandView: { _0: 'T2' } });
  assert.deepEqual(commandForTileInteraction('t2', { ...multiview, expandedTileID: 'T2' }, 'dblclick'), { restoreGrid: {} });
  assert.equal(commandForTileInteraction('missing', multiview, 'click'), null);
  assert.equal(commandForTileInteraction('T1', singlePlaying, 'click'), null);
});

test('shouldIgnoreKeyEvent skips modifiers, editable inputs, and native single-video Space', () => {
  assert.equal(shouldIgnoreKeyEvent({ key: ' ', metaKey: true }, singlePlaying), true);
  assert.equal(shouldIgnoreKeyEvent({ key: 'k', ctrlKey: true }, singlePlaying), true);
  assert.equal(shouldIgnoreKeyEvent({ key: 'a', altKey: true }, multiview), true);
  assert.equal(shouldIgnoreKeyEvent({ key: ' ', defaultPrevented: true }, multiview), true);
  assert.equal(shouldIgnoreKeyEvent({ key: 'k', target: { tagName: 'INPUT' } }, singlePlaying), true);
  assert.equal(shouldIgnoreKeyEvent({ key: ' ', target: { tagName: 'VIDEO' } }, singlePlaying), true);
  assert.equal(shouldIgnoreKeyEvent({ key: ' ', target: { tagName: 'VIDEO' } }, multiview), false);
  assert.equal(shouldIgnoreKeyEvent({ key: 'ArrowRight', target: { tagName: 'VIDEO' } }, singlePlaying), false);
});
