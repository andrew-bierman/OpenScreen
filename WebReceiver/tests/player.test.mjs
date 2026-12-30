import test from 'node:test';
import assert from 'node:assert/strict';

import { SOUND_BLOCKED_MESSAGE, SOURCE_FAILED_MESSAGE, isHlsUrl } from '../media-slot.mjs';
import { ReceiverPlayer } from '../player.mjs';
import { CAPTIONS_FAILED_MESSAGE, DUPLICATE_VIEW_NOTICE, VIEW_LIMIT_NOTICE, generateId } from '../state-machine.mjs';
import { isValidUuid } from '../protocol.mjs';
import { FakeView, fakeHls, settle } from './fakes.mjs';

const url = (name) => `https://cdn.example.org/${name}`;
const load = (name, extra = {}) => ({ load: { _0: url(name), title: name, ...extra } });
const enqueue = (name) => ({ enqueue: { _0: url(name), title: name } });
const addView = (name) => ({ addView: { _0: url(name), title: name } });

function makePlayer({ Hls } = {}) {
  const view = new FakeView();
  const statuses = [];
  const time = { now: 0 };
  const player = new ReceiverPlayer(view, {
    onStatus: (status) => statuses.push(status),
    getHls: () => Hls,
    clock: () => time.now,
  });
  const advance = (seconds) => {
    for (let i = 0; i < seconds; i += 1) {
      time.now += 1_000;
      player.tick();
    }
  };
  return { player, view, video: view.primaryVideo, statuses, advance };
}

test('status follows the video element, not the last command', () => {
  const { player, video, statuses } = makePlayer();
  assert.equal(player.dispatch(load('a.mp4')).phase, 'Loading');
  assert.equal(player.dispatch({ play: {} }).phase, 'Loading', 'nothing is playing before media arrives');
  video.ready(90);
  assert.equal(statuses.at(-1).phase, 'Playing');
  assert.equal(statuses.at(-1).duration, 90);
  video.readyState = 2;
  video.emit('waiting');
  assert.equal(statuses.at(-1).phase, 'Buffering');
  video.readyState = 4;
  assert.equal(player.dispatch({ pause: {} }).phase, 'Paused');
});

test('advances through the queue when an item ends, then stays on the last one', () => {
  const { player, video } = makePlayer();
  player.dispatch(load('a.mp4'));
  player.dispatch(enqueue('b.mp4'));
  video.ready();
  video.finish();
  assert.equal(video.src, url('b.mp4'));
  let status = player.refresh();
  assert.equal(status.currentTitle, 'b.mp4');
  assert.equal(status.phase, 'Loading');
  video.ready();
  video.finish();
  status = player.refresh();
  assert.equal(status.phase, 'Ended');
  assert.equal(status.currentTitle, 'b.mp4');
  // An addition after the end starts at once.
  assert.equal(player.dispatch(enqueue('c.mp4')).currentTitle, 'c.mp4');
  assert.equal(video.src, url('c.mp4'));
});

test('`next` on the last item leaves it playing', () => {
  const { player, video } = makePlayer();
  player.dispatch(load('a.mp4'));
  video.ready();
  assert.equal(player.dispatch({ next: {} }).phase, 'Playing');
  assert.equal(video.src, url('a.mp4'));
});

test('stop clears the queue, so the next addition plays instead of an old item', () => {
  const { player, video } = makePlayer();
  player.dispatch(load('a.mp4'));
  player.dispatch(enqueue('b.mp4'));
  const stopped = player.dispatch({ stop: {} });
  assert.equal(stopped.phase, 'Idle');
  assert.equal(stopped.queueCount, 0);
  assert.equal(video.src, '');
  player.dispatch(enqueue('c.mp4'));
  assert.equal(video.src, url('c.mp4'));
});

test('an address already queued is not added twice', () => {
  const { player } = makePlayer();
  player.dispatch(load('a.mp4'));
  assert.equal(player.dispatch(enqueue('a.mp4')).queueCount, 1);
});

test('the first subtitle track starts selected, and item IDs match in either case', () => {
  const { player, view } = makePlayer();
  const subtitles = ['en', 'es'].map((language) => ({ url: url(`${language}.vtt`), language, label: language }));
  const status = player.dispatch(load('a.mp4', { subtitles }));
  assert.equal(status.selectedSubtitle, 0);
  assert.equal(view.selectedSubtitle, 0);
  const itemID = status.currentID.toLowerCase();
  assert.equal(player.dispatch({ selectSubtitle: { _0: 1, itemID } }).selectedSubtitle, 1);
  assert.equal(player.dispatch({ selectSubtitle: { itemID } }).selectedSubtitle, undefined);
  assert.equal(view.selectedSubtitle, null);
});

test('a caption failure is reported until the viewer chooses again, and not to a phone that may not see it', () => {
  const { player, video } = makePlayer();
  const subtitles = ['en', 'es'].map((language) => ({ url: url(`${language}.srt`), language, label: language }));
  const { currentID: itemID } = player.dispatch(load('a.mp4', { subtitles, isPrivate: true }));
  video.ready();
  player.reportCaptionFailure();
  const status = player.refresh();
  assert.deepEqual([status.phase, status.message], ['Playing', CAPTIONS_FAILED_MESSAGE]);
  assert.equal(player.machine.snapshot({ redact: true }).message, undefined);
  assert.equal(player.dispatch({ selectSubtitle: { _0: 1, itemID } }).message, undefined);
  player.reportCaptionFailure();
  assert.equal(player.dispatch({ selectSubtitle: { itemID } }).message, undefined);
  player.reportCaptionFailure();
  assert.equal(player.refresh().message, undefined, 'captions are off');
});

test('every Multiview tile gets its own source, and existing tiles are never reloaded', () => {
  const { player, view, video } = makePlayer();
  const first = player.dispatch(load('main.mp4'));
  assert.equal(first.multiviewLimit, 4, 'the phone hides Multiview without a limit');
  video.ready();
  let status = player.dispatch(addView('one.mp4'));
  assert.equal(status.phase, 'Multiview');
  assert.deepEqual(status.tiles.map((tile) => tile.title), ['main.mp4', 'one.mp4']);
  assert.equal(status.tiles[0].id, first.currentID);
  assert.equal(status.tiles[0].phase, 'Playing');
  const [one] = view.tiles.values();
  assert.equal(one.src, url('one.mp4'));
  one.ready();
  one.currentTime = 12;

  status = player.dispatch(addView('two.mp4'));
  assert.equal(one.currentTime, 12);
  assert.equal(video.src, url('main.mp4'));
  assert.deepEqual([video.muted, one.muted], [false, true]);
  assert.equal(JSON.stringify(status).includes('cdn.example.org'), false, 'tile addresses stay on the receiver');

  player.dispatch({ focusAudio: { _0: status.tiles[1].id } });
  assert.deepEqual([video.muted, one.muted], [true, false]);

  assert.equal(player.dispatch(addView('two.mp4')).message, DUPLICATE_VIEW_NOTICE);
  player.dispatch(addView('three.mp4'));
  status = player.dispatch(addView('four.mp4'));
  assert.equal(status.message, VIEW_LIMIT_NOTICE);
  assert.equal(status.tiles.length, 4);
});

test('Multiview holds queue commands and hands playback back when it closes', () => {
  const { player, view, video } = makePlayer();
  player.dispatch(load('a.mp4'));
  player.dispatch(enqueue('b.mp4'));
  video.ready();
  player.dispatch(addView('one.mp4'));
  assert.equal(player.dispatch({ next: {} }).currentTitle, 'a.mp4');
  video.finish();
  assert.equal(video.src, url('a.mp4'), 'the queue waits behind the grid');
  const status = player.dispatch({ exitMultiview: {} });
  assert.equal(status.currentTitle, 'b.mp4');
  assert.equal(video.src, url('b.mp4'));
  assert.equal(view.tiles.size, 0);
});

test('closing the grid does not replay a finished last item', () => {
  const { player, video } = makePlayer();
  player.dispatch(load('a.mp4'));
  video.ready();
  player.dispatch(addView('one.mp4'));
  video.finish();
  assert.equal(player.dispatch({ exitMultiview: {} }).phase, 'Ended');
  assert.equal(video.paused, true);
});

test('pause covers every tile, including one added later, and play resumes them', () => {
  const { player, view } = makePlayer();
  player.dispatch(addView('one.mp4'));
  player.dispatch({ pause: {} });
  player.dispatch(addView('two.mp4'));
  assert.deepEqual([...view.tiles.values()].map((video) => video.paused), [true, true]);
  player.dispatch({ play: {} });
  assert.deepEqual([...view.tiles.values()].map((video) => video.paused), [false, false]);
});

test('removing the tile with audio moves audio to the first one left', () => {
  const { player, view } = makePlayer();
  const { tiles } = player.dispatch(addView('one.mp4'));
  player.dispatch(addView('two.mp4'));
  const status = player.dispatch({ removeView: { _0: tiles[0].id } });
  assert.deepEqual(status.tiles.map((tile) => [tile.title, tile.hasAudio]), [['two.mp4', true]]);
  assert.equal([...view.tiles.values()][0].muted, false);
  assert.equal(player.dispatch({ removeView: { _0: status.tiles[0].id } }).phase, 'Idle');
});

test('retries a fatal stream error twice from the same position, then reports the failure', () => {
  const { Hls, instances } = fakeHls();
  const { player, video, advance } = makePlayer({ Hls });
  player.dispatch(load('live.m3u8'));
  video.ready(60);
  video.currentTime = 25;
  instances[0].fatal();
  assert.equal(player.refresh().phase, 'Loading');
  assert.equal(instances[0].destroyed, true);
  advance(1);
  assert.equal(instances.length, 2);
  video.ready(60);
  assert.equal(video.currentTime, 25);

  instances[1].fatal();
  advance(3);
  assert.equal(instances.length, 3);
  instances[2].fatal();
  const status = player.refresh();
  assert.equal(status.phase, 'Failed');
  assert.equal(status.message, SOURCE_FAILED_MESSAGE);
  advance(60);
  assert.equal(instances.length, 3);

  assert.equal(player.dispatch({ retryCurrent: {} }).phase, 'Loading');
  assert.equal(instances.length, 4);
});

test('an unsupported source fails at once, a dropped connection is retried', () => {
  const { player, video, advance } = makePlayer();
  player.dispatch(load('a.mp4'));
  video.fail(4);
  assert.equal(player.refresh().phase, 'Failed');
  player.dispatch({ retryCurrent: {} });
  video.fail(2);
  assert.equal(player.refresh().phase, 'Loading');
  assert.equal(video.src, '');
  advance(1);
  assert.equal(video.src, url('a.mp4'));
});

test('reloads a stalled stream but never one the viewer paused', () => {
  const { Hls, instances } = fakeHls();
  const { player, video, advance } = makePlayer({ Hls });
  player.dispatch(load('live.m3u8'));
  video.ready();
  player.dispatch({ pause: {} });
  advance(60);
  assert.equal(instances.length, 1);
  player.dispatch({ play: {} });
  advance(9);
  assert.equal(instances.length, 1);
  advance(1);
  assert.equal(instances.length, 2);
  // Never loads again: one more attempt after the longer window, then the source is left alone.
  advance(120);
  assert.equal(instances.length, 3);
});

test('playback progress restores the reload budget', () => {
  const { Hls, instances } = fakeHls();
  const { player, video, advance } = makePlayer({ Hls });
  player.dispatch(load('live.m3u8'));
  for (let round = 1; round <= 4; round += 1) {
    video.ready();
    video.currentTime += 5;
    advance(1);
    instances.at(-1).fatal();
    advance(1);
    assert.equal(instances.length, round + 1);
  }
});

test('blocked sound falls back to muted playback until someone interacts', async () => {
  const { player, video } = makePlayer();
  video.blocksSound = true;
  player.dispatch(load('a.mp4'));
  await settle();
  video.ready();
  assert.equal(video.muted, true);
  const status = player.refresh();
  assert.equal(status.phase, 'Playing');
  assert.equal(status.message, SOUND_BLOCKED_MESSAGE);
  video.blocksSound = false;
  player.unblockSound();
  assert.equal(video.muted, false);
  assert.equal(player.refresh().message, undefined);
});

test('IDs stay unique without randomUUID, which plain-HTTP origins lack', () => {
  const crypto = { getRandomValues: (bytes) => globalThis.crypto.getRandomValues(bytes) };
  const ids = new Set(Array.from({ length: 50 }, () => generateId(crypto)));
  assert.equal(ids.size, 50);
  for (const id of ids) assert.ok(isValidUuid(id));
});

test('recognizes HLS addresses by path', () => {
  assert.ok(isHlsUrl('https://a.example/x/master.M3U8?token=1'));
  assert.equal(isHlsUrl('https://a.example/x.m3u8x/video.mp4'), false);
});
