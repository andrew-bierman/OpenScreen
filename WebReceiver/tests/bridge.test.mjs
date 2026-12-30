import test from 'node:test';
import assert from 'node:assert/strict';

import { ReceiverBridge, UNNAMED_CONTROLLER, isBridgeUrl } from '../bridge.mjs';
import { WIRE_MAX_BYTES, utf8ByteLength } from '../protocol.mjs';
import { FakeSocket } from './fakes.mjs';

function makeBridge() {
  const sockets = [];
  const timers = [];
  const time = { now: 0 };
  const commands = [];
  const disconnected = [];
  const state = { status: { phase: 'Idle', position: 0, queueCount: 0 } };
  const bridge = new ReceiverBridge('ws://127.0.0.1:9000', {
    capabilities: { family: 'webReceiver' },
    execute: (command, controllerID, metadata) => {
      commands.push({ command, controllerID, metadata });
      bridge.publish(state.status); // The player reports every refresh, including this one.
      return { outcome: { applied: {} } };
    },
    getStatus: (controllerID) => ({ ...state.status, viewer: controllerID }),
    onDisconnect: (controllerID) => disconnected.push(controllerID),
    createSocket: () => sockets[sockets.push(new FakeSocket()) - 1],
    setTimeout: (callback, delay) => timers.push({ callback, delay }),
    clearTimeout: () => {},
    clock: () => time.now,
    random: () => 1,
  });
  bridge.connect();
  return { bridge, sockets, timers, time, commands, disconnected, state };
}

test('announces itself, then answers each valid command exactly once', () => {
  const { sockets, commands } = makeBridge();
  sockets[0].open();
  assert.deepEqual(sockets[0].sent, [
    { capabilities: { family: 'webReceiver' }, status: { phase: 'Idle', position: 0, queueCount: 0, viewer: null } },
  ]);
  sockets[0].receive({ command: { status: {} } });
  assert.equal(sockets[0].sent.length, 2);
  assert.deepEqual(sockets[0].sent[1].sessionResponse, { outcome: { applied: {} } });
  assert.equal('controllerID' in sockets[0].sent[1], false);
  assert.deepEqual(commands, [{ command: { status: {} }, controllerID: UNNAMED_CONTROLLER, metadata: null }]);
});

test('ignores malformed, invalid and oversized messages', () => {
  const { sockets, commands } = makeBridge();
  sockets[0].open();
  for (const message of ['{', 'null', '[]', '{}', '{"command":{"seek":{"_0":-1}}}',
    '{"command":{"play":{}},"sessionCommand":{"sessionID":"text","takeover":false}}',
    '{"command":{"play":{}},"controllerID":""}', ' '.repeat(WIRE_MAX_BYTES + 1)]) {
    sockets[0].receive(message);
  }
  assert.deepEqual(commands, []);
  assert.equal(sockets[0].sent.length, 1);
});

test('pushes phase changes at once and the playhead once a second', () => {
  const { bridge, sockets, time, state } = makeBridge();
  bridge.publish({ phase: 'Loading', position: 0 });
  assert.equal(sockets[0].sent.length, 0, 'nothing is sent before the link opens');
  sockets[0].open();
  const publish = bridge.publish.bind(bridge);
  bridge.publish = (status) => {
    state.status = status;
    publish(status);
  };
  bridge.publish({ phase: 'Playing', position: 1 });
  bridge.publish({ phase: 'Playing', position: 1.25 });
  time.now = 1_000;
  bridge.publish({ phase: 'Playing', position: 2 });
  time.now = 5_000;
  bridge.publish({ phase: 'Playing', position: 2 });
  bridge.publish({ phase: 'Paused', position: 2 });
  assert.deepEqual(
    sockets[0].sent.slice(1).map(({ status }) => [status.phase, status.position]),
    [['Playing', 1], ['Playing', 2], ['Paused', 2]],
  );
});

test('shrinks a status that is too large to send', () => {
  const { bridge, sockets, state } = makeBridge();
  sockets[0].open();
  state.status = { phase: 'Playing', position: 0, currentTitle: '🎬'.repeat(WIRE_MAX_BYTES) };
  bridge.publish(state.status);
  assert.ok(utf8ByteLength(JSON.stringify(sockets[0].sent[1])) <= WIRE_MAX_BYTES);
});

test('backs off while the link fails and starts over after a stable one', () => {
  const { bridge, sockets, timers, time, state } = makeBridge();
  for (const expected of [1_000, 2_000, 4_000, 8_000, 16_000, 30_000, 30_000]) {
    sockets.at(-1).drop();
    assert.equal(timers.at(-1).delay, expected);
    timers.at(-1).callback();
  }
  // Opening is not enough to count as stable.
  sockets.at(-1).open();
  sockets.at(-1).drop();
  assert.equal(timers.at(-1).delay, 30_000);

  bridge.reconnectNow();
  state.status = { phase: 'Playing', position: 40, queueCount: 1 };
  sockets.at(-1).open();
  assert.equal(sockets.at(-1).sent[0].status.position, 40, 'a new link starts with the present state');
  time.now += 10_000;
  sockets.at(-1).drop();
  assert.equal(timers.at(-1).delay, 1_000);
});

test('reports a change back to the state from before the link dropped', () => {
  const { bridge, sockets, timers, state } = makeBridge();
  const paused = { phase: 'Paused', position: 5 };
  const playing = { phase: 'Playing', position: 5 };
  sockets[0].open();
  state.status = paused;
  bridge.publish(paused);
  sockets[0].drop();
  state.status = playing;
  timers.at(-1).callback();
  sockets[1].open();
  state.status = paused;
  bridge.publish(paused);
  assert.deepEqual(sockets[1].sent.map(({ status }) => status.phase), ['Playing', 'Paused']);
});

test('stays closed once closed, and accepts only WebSocket addresses', () => {
  const { bridge, sockets } = makeBridge();
  bridge.close();
  sockets[0].drop();
  bridge.connect();
  assert.equal(sockets.length, 1);
  assert.ok(isBridgeUrl('wss://bridge.example/tv'));
  assert.equal(isBridgeUrl('https://bridge.example'), false);
  assert.equal(isBridgeUrl('nonsense'), false);
  assert.equal(isBridgeUrl(null), false);
});

test('rejects multibyte incoming frames whose UTF-8 byte length exceeds WIRE_MAX_BYTES', () => {
  const { sockets, commands } = makeBridge();
  sockets[0].open();
  const payload = JSON.stringify({
    command: {
      load: {
        _0: 'https://cdn.example.org/live.m3u8',
        title: '中'.repeat(6000),
      },
    },
  });
  assert.ok(payload.length < WIRE_MAX_BYTES, 'character length stays below wire max');
  assert.ok(utf8ByteLength(payload) > WIRE_MAX_BYTES, 'UTF-8 byte length exceeds wire max');
  sockets[0].receive(payload);
  assert.deepEqual(commands, []);
});

test('gives each named controller its own view and reports when one leaves', () => {
  const { bridge, sockets, commands, disconnected, state } = makeBridge();
  const [socket] = sockets;
  socket.open();
  socket.receive({ controllerID: 'a', command: { status: {} } });
  socket.sent.length = 0;
  state.status = { phase: 'Playing', position: 3 };
  socket.receive({ controllerID: 'b', command: { play: {} } });
  assert.deepEqual(commands.map(({ controllerID }) => controllerID), ['a', 'b']);
  assert.deepEqual(
    socket.sent.map(({ controllerID, status, sessionResponse }) => [controllerID, status.viewer, Boolean(sessionResponse)]),
    [['b', 'b', true], ['a', 'a', false]],
    'the sender gets the reply and the other controller gets the change',
  );

  socket.receive({ controllerID: 'a', disconnected: true });
  socket.receive({ controllerID: 'a', disconnected: true });
  assert.deepEqual(disconnected, ['a']);
  socket.sent.length = 0;
  bridge.publish({ phase: 'Paused', position: 3 });
  assert.deepEqual(socket.sent.map(({ controllerID }) => controllerID), ['b']);
  socket.drop();
  assert.deepEqual(disconnected, ['a', 'b'], 'a lost link disconnects everyone on it');
});
