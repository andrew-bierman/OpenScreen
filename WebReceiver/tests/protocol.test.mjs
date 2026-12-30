import test from 'node:test';
import assert from 'node:assert/strict';
import fs from 'node:fs';
import path from 'node:path';
import { fileURLToPath } from 'node:url';

import {
  PROTOCOL_VERSION,
  WIRE_MAX_BYTES,
  RECEIVER_PHASES,
  WEB_RECEIVER_CAPABILITIES,
  encodePacket,
  encodePacketText,
  fitsUtf8Bytes,
  framePacket,
  parseLengthPrefixedFrame,
  shortenTitle,
  shrinkStatus,
  utf8ByteLength,
  validateCommand,
  validatePairingHello,
  validatePairingResponse,
} from '../protocol.mjs';
import { ReceiverStateMachine } from '../state-machine.mjs';

const __dirname = path.dirname(fileURLToPath(import.meta.url));
const fixturesDir = path.resolve(__dirname, '..', '..', 'Fixtures', 'Protocol');

function loadFixture(name) {
  return JSON.parse(fs.readFileSync(path.join(fixturesDir, name), 'utf8'));
}

test('validates golden receiver-commands.json vectors', () => {
  const fixture = loadFixture('receiver-commands.json');
  assert.equal(fixture.protocolVersion, PROTOCOL_VERSION);
  assert.ok(fixture.vectors.length > 0);

  for (const vector of fixture.vectors) {
    assert.equal(
      validateCommand(vector.command),
      vector.valid,
      `Expected vector "${vector.name}" validity to be ${vector.valid}`,
    );
  }
});

test('validates golden receiver-capabilities.json parity for webReceiver', () => {
  const fixture = loadFixture('receiver-capabilities.json');
  assert.equal(fixture.protocolVersion, PROTOCOL_VERSION);

  const webCaps = fixture.capabilities.find((entry) => entry.family === 'webReceiver');
  assert.ok(webCaps, 'webReceiver capability entry must exist');
  assert.deepEqual(webCaps, WEB_RECEIVER_CAPABILITIES);
});

test('validates golden pairing-wire.json vectors', () => {
  const fixture = loadFixture('pairing-wire.json');
  assert.equal(fixture.protocolVersion, PROTOCOL_VERSION);

  for (const hello of fixture.hellos) {
    assert.equal(
      validatePairingHello(hello.payload),
      hello.valid,
      `Hello vector "${hello.name}" mismatch`,
    );
  }

  for (const response of fixture.responses) {
    assert.equal(
      validatePairingResponse(response.payload),
      response.valid,
      `Response vector "${response.name}" mismatch`,
    );
  }
});

test('round-trips length-prefixed frames and enforces size limits', () => {
  const fixture = loadFixture('receiver-status.json');
  for (const entry of fixture.statuses) {
    const frame = framePacket({ status: entry.status });
    const decoded = parseLengthPrefixedFrame(frame);
    assert.deepEqual(decoded, { status: entry.status });
  }

  // Rejects 0-length and > WIRE_MAX_BYTES headers
  const zeroHeader = new Uint8Array([0, 0, 0, 0, 123, 125]);
  assert.equal(parseLengthPrefixedFrame(zeroHeader), null);

  const oversizedHeader = new Uint8Array(4);
  new DataView(oversizedHeader.buffer).setUint32(0, WIRE_MAX_BYTES + 1, false);
  assert.equal(parseLengthPrefixedFrame(oversizedHeader), null);
});

test('shrinks oversized status packets by shortening titles and trimming queue/subtitles', () => {
  const hugeTitle = 'A'.repeat(400);
  const status = {
    phase: RECEIVER_PHASES.PLAYING,
    position: 10,
    queueCount: 2,
    currentTitle: hugeTitle,
    currentID: '550E8400-E29B-41D4-A716-446655440001',
    queue: {
      firstIndex: 0,
      items: [
        { id: '550E8400-E29B-41D4-A716-446655440001', title: 'One' },
        { id: '550E8400-E29B-41D4-A716-446655440002', title: 'Two' },
      ],
    },
    subtitles: [{ label: 'English', language: 'en' }],
    selectedSubtitle: 0,
  };

  const step1 = shrinkStatus(status);
  assert.equal(step1.shrunk, true);
  assert.ok(step1.status.currentTitle.length <= 80);

  const step2 = shrinkStatus(step1.status);
  assert.equal(step2.shrunk, true);
  assert.equal(step2.status.queue.items.length, 1);

  const step3 = shrinkStatus(step2.status);
  assert.equal(step3.shrunk, true);
  assert.equal(step3.status.queue.items.length, 0);

  const step4 = shrinkStatus(step3.status);
  assert.equal(step4.shrunk, true);
  assert.equal(step4.status.subtitles, undefined);
});

test('ReceiverStateMachine handles load, enqueue, subtitles, seek, stop, and multiview', () => {
  const events = [];
  const sm = new ReceiverStateMachine((event) => events.push(event));

  const loadStatus = sm.apply({
    load: {
      _0: 'https://cdn.example.org/streams/main.m3u8',
      title: 'Main Stream',
      isPrivate: true,
      subtitles: [
        { url: 'https://cdn.example.org/captions/en.vtt', language: 'en', label: 'English', format: 'vtt' },
      ],
    },
  });
  assert.equal(loadStatus.phase, RECEIVER_PHASES.LOADING);
  assert.equal(loadStatus.queueCount, 1);
  assert.equal(loadStatus.subtitles.length, 1);

  const itemID = loadStatus.currentID;
  const subStatus = sm.apply({ selectSubtitle: { _0: 0, itemID } });
  assert.equal(subStatus.selectedSubtitle, 0);

  const playStatus = sm.apply({ play: {} });
  assert.equal(playStatus.phase, RECEIVER_PHASES.PLAYING);

  const seekStatus = sm.apply({ seek: { _0: 42.5 } });
  assert.equal(seekStatus.position, 42.5);

  // Stop clears private items
  const stopStatus = sm.apply({ stop: {} });
  assert.equal(stopStatus.phase, RECEIVER_PHASES.IDLE);
  assert.equal(stopStatus.queueCount, 0);

  // Multiview flow
  const mv1 = sm.apply({
    addView: { _0: 'https://cdn.example.org/streams/cam1.m3u8', title: 'Cam 1' },
  });
  assert.equal(mv1.phase, RECEIVER_PHASES.MULTIVIEW);
  assert.equal(mv1.tiles.length, 1);
  assert.equal(mv1.tiles[0].hasAudio, true);

  const mv2 = sm.apply({
    addView: { _0: 'https://cdn.example.org/streams/cam2.m3u8', title: 'Cam 2' },
  });
  assert.equal(mv2.tiles.length, 2);
  const focused = sm.apply({ focusAudio: { _0: mv2.tiles[1].id } });
  assert.equal(focused.tiles[0].hasAudio, false);
  assert.equal(focused.tiles[1].hasAudio, true);

  const exited = sm.apply({ exitMultiview: {} });
  assert.equal(exited.phase, RECEIVER_PHASES.IDLE);
  assert.equal(exited.tiles, undefined);
  assert.ok(events.length > 0);
});

test('utf8ByteLength and fitsUtf8Bytes match TextEncoder across ASCII, multibyte, emoji, and lone surrogates', () => {
  const encoder = new TextEncoder();
  const samples = [
    '',
    'OpenScreen TV',
    'café naïve résumé',
    '日本語テスト映像',
    '🎬'.repeat(80),
    'A\u0080\u07ff\u0800\uffff😀',
    '\ud800',
    '\udfff',
    'a\ud800b\udfffc',
    '\ud83d\ud83d\ude00',
    '中'.repeat(5462),
  ];

  for (const sample of samples) {
    const expected = encoder.encode(sample).byteLength;
    assert.equal(utf8ByteLength(sample), expected, `utf8ByteLength mismatch for ${JSON.stringify(sample)}`);
    assert.equal(fitsUtf8Bytes(sample, expected), true);
    if (expected > 0) {
      assert.equal(fitsUtf8Bytes(sample, expected - 1), false);
    }
    assert.equal(fitsUtf8Bytes(sample, expected + 1), true);
  }
});

test('shortenTitle matches reference truncation across code-point and byte boundaries without splitting surrogates', () => {
  const encoder = new TextEncoder();
  function referenceShorten(title) {
    const chars = [...title];
    if (chars.length <= 80 && encoder.encode(title).byteLength <= 320) return title;
    let result = '';
    for (const ch of chars.slice(0, 79)) {
      if (encoder.encode(result + ch).byteLength > 317) break;
      result += ch;
    }
    return result + '…';
  }

  const samples = [
    '',
    'Short Title',
    'A'.repeat(80),
    'A'.repeat(81),
    '中'.repeat(80),
    '中'.repeat(81),
    '🎬'.repeat(79),
    '🎬'.repeat(80),
    '🎬'.repeat(81),
    `${'🎬'.repeat(78)}a🎬a`,
    `${'🎬'.repeat(78)}中中a`,
    `${'a'.repeat(79)}🎬`,
    `${'a'.repeat(79)}🎬b`,
    `a\ud800${'中'.repeat(80)}`,
  ];

  for (const sample of samples) {
    const actual = shortenTitle(sample);
    assert.equal(actual, referenceShorten(sample), `shortenTitle mismatch for length ${sample.length}`);
    assert.ok(utf8ByteLength(actual) <= 320);
  }
});

test('encodePacketText shrinks oversized status without mutating caller input and matches encodePacket', () => {
  const originalItems = Array.from({ length: 30 }, (_, index) => ({
    id: `550E8400-E29B-41D4-A716-4466554400${String(index).padStart(2, '0')}`,
    title: `Episode ${index} ${'X'.repeat(600)}`,
  }));
  const status = {
    phase: RECEIVER_PHASES.PLAYING,
    position: 42,
    queueCount: originalItems.length,
    currentID: originalItems[20].id,
    currentTitle: '🎬'.repeat(150),
    queue: { firstIndex: 0, items: originalItems },
    subtitles: [{ label: 'English', language: 'en' }],
    selectedSubtitle: 0,
  };
  const snapshot = structuredClone(status);

  const text = encodePacketText({ status });
  const bytes = encodePacket({ status });
  assert.deepEqual(status, snapshot, 'encodePacketText must not mutate the input status');
  assert.equal(new TextDecoder().decode(bytes), text);
  assert.ok(bytes.byteLength <= WIRE_MAX_BYTES);
  const decoded = JSON.parse(text);
  assert.ok(decoded.status.currentTitle.endsWith('…'));
  assert.ok(decoded.status.queue.items.length < originalItems.length);
  assert.ok(decoded.status.queue.firstIndex > 0, 'items farthest from currentID should trim first');

  assert.throws(
    () => encodePacketText({ extra: 'A'.repeat(WIRE_MAX_BYTES + 1) }),
    RangeError,
  );
});
