import test from 'node:test';
import assert from 'node:assert/strict';
import fs from 'node:fs';

import { ReceiverPlayer } from '../player.mjs';
import { ReceiverSession, parseSessionCommand } from '../session.mjs';
import { REDACTED_TITLE } from '../state-machine.mjs';
import { FakeView } from './fakes.mjs';

const vectors = JSON.parse(
  fs.readFileSync(new URL('../../Fixtures/Protocol/session-reconciliation.json', import.meta.url), 'utf8'),
);
const url = (name) => `https://cdn.example.org/${name}`;
const load = (name, isPrivate = false) => ({ load: { _0: url(name), title: name, isPrivate } });
const enqueue = (name, isPrivate = false) => ({ enqueue: { _0: url(name), title: name, isPrivate } });
const addView = (name, isPrivate = false) => ({ addView: { _0: url(name), title: name, isPrivate } });

function makeSession(options) {
  const view = new FakeView();
  const player = new ReceiverPlayer(view, { getHls: () => undefined, onAdvance: () => session.advanceRevision() });
  const session = new ReceiverSession(player, options);
  return { session, player, view, video: view.primaryVideo };
}

for (const { name, sessionID, steps } of vectors.scenarios) {
  test(`shared vector: ${name}`, () => {
    const { session, player } = makeSession({ sessionID });
    steps.forEach((step, index) => {
      if (step.disconnect) {
        session.controllerDisconnected(step.controller);
        return;
      }
      const metadata = step.sessionCommand ? parseSessionCommand(step.sessionCommand) : null;
      const response = session.execute(step.command, step.controller, metadata);
      const { acknowledgedOperationID, ...expected } = step.expect;
      assert.deepEqual({
        outcome: response.outcome,
        revision: response.revision.value,
        activeController: response.activeControllerID?.rawValue ?? null,
        queueCount: player.machine.queue.length,
      }, expected, `step ${index + 1}`);
      assert.deepEqual(response.sessionID, { rawValue: sessionID });
      if (acknowledgedOperationID) {
        assert.deepEqual(response.acknowledgedOperationID, { rawValue: acknowledgedOperationID });
      }
    });
  });
}

test('moving on by itself makes commands for the old revision stale', () => {
  const { session, video } = makeSession();
  session.execute(load('a.mp4'), 'phone');
  const { revision } = session.execute(enqueue('b.mp4'), 'phone');
  video.ready();
  video.finish();
  assert.equal(session.revision, revision.value + 1);
  const next = { sessionID: session.sessionID, operationID: 'op', expectedRevision: revision.value, takeover: false };
  assert.ok(session.execute({ next: {} }, 'phone', next).outcome.rejected._0.staleRevision);
});

test('a reply reports the revision after an addition started the next video', () => {
  const { session, video } = makeSession();
  session.execute(load('a.mp4'), 'phone');
  video.ready();
  video.finish();
  const response = session.execute(enqueue('b.mp4'), 'phone');
  assert.equal(response.revision.value, 3);
  assert.equal(video.src, url('b.mp4'));
});

test('queue commands held by Multiview are acknowledged without a new revision', () => {
  const { session } = makeSession();
  session.execute(load('a.mp4'), 'phone');
  const { revision } = session.execute(addView('one.mp4'), 'phone');
  const held = session.execute({ next: {} }, 'phone');
  assert.deepEqual(held.outcome, { applied: {} });
  assert.deepEqual(held.revision, revision);
  assert.ok(session.execute({ next: {} }, 'other').outcome.rejected._0.controllerConflict);
});

test('only the last 512 operations are remembered', () => {
  const { session } = makeSession();
  const run = (operationID) => session.execute({ pause: {} }, 'phone', {
    sessionID: session.sessionID, operationID, expectedRevision: null, takeover: false,
  }).outcome;
  run('first');
  for (let i = 0; i < 511; i += 1) run(`op-${i}`);
  assert.deepEqual(run('first'), { duplicate: {} });
  run('one-more');
  assert.deepEqual(run('first'), { applied: {} });
});

test('timestamps use the Apple epoch and never go back', () => {
  let now = Date.UTC(2001, 0, 1, 0, 0, 10);
  const { session } = makeSession({ now: () => now });
  assert.equal(session.execute({ status: {} }, 'phone').updatedAt, 10);
  now -= 5_000;
  assert.equal(session.execute({ status: {} }, 'phone').updatedAt, 10);
});

test('private titles and captions are hidden from other controllers', () => {
  const { session, player } = makeSession();
  const subtitles = [{ url: url('en.vtt'), language: 'en', label: 'Secret' }];
  session.execute({ load: { _0: url('a.mp4'), title: 'Secret film', isPrivate: true, subtitles } }, 'phone');
  session.execute(addView('Secret cam', true), 'phone');
  const redacted = player.machine.snapshot({ redact: true });
  assert.equal(JSON.stringify(redacted).includes('Secret'), false);
  assert.equal(redacted.currentTitle, REDACTED_TITLE);
  assert.equal(player.machine.snapshot().currentTitle, 'Secret film');
});

test('when the owner leaves, private playback stops and the next public item starts', () => {
  const { session, player, video } = makeSession();
  session.execute(load('secret.mp4', true), 'phone');
  session.execute(enqueue('b.mp4'), 'phone');
  session.controllerDisconnected('phone');
  assert.equal(video.src, url('b.mp4'));
  assert.equal(player.refresh().queueCount, 1);
});

test('behind the grid, the next public item waits until the grid closes', () => {
  const { session, player, view, video } = makeSession();
  session.execute(load('secret.mp4', true), 'phone');
  session.execute(enqueue('b.mp4'), 'phone');
  session.execute(addView('one.mp4'), 'phone');
  session.controllerDisconnected('phone');
  assert.equal(video.src, '');
  let status = player.refresh();
  assert.deepEqual(status.tiles.map((tile) => [tile.title, tile.hasAudio]), [['one.mp4', true]]);
  assert.equal([...view.tiles.values()][0].muted, false);
  session.execute({ exitMultiview: {} }, 'phone');
  status = player.refresh();
  assert.equal(status.currentTitle, 'b.mp4');
  assert.equal(video.src, url('b.mp4'));
});

test('malformed session metadata is unreadable', () => {
  const valid = { sessionID: { rawValue: 's' }, operationID: { rawValue: 'o' }, takeover: false };
  assert.ok(parseSessionCommand(valid));
  for (const change of [
    { sessionID: 's' },
    { operationID: undefined },
    { takeover: undefined },
    { expectedRevision: 3 },
    { expectedRevision: { value: -1 } },
    { expectedRevision: { value: 1.5 } },
  ]) assert.equal(parseSessionCommand({ ...valid, ...change }), null, JSON.stringify(change));
});
