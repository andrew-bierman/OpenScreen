import test from 'node:test';
import assert from 'node:assert/strict';
import fs from 'node:fs';

import { CaptionLoader, MAX_CAPTION_BYTES, captionFormat, fetchCaptions, srtToWebVTT } from '../captions.mjs';

const vectors = JSON.parse(fs.readFileSync(new URL('../../Fixtures/Protocol/srt-conversion.json', import.meta.url)));
const address = 'https://cdn.example.org/en.srt?token=secret';
const vtt = (text) => `WEBVTT\n\n00:00.000 --> 00:01.000\n${text}\n`;
const track = (name, format = 'vtt') => ({ url: `https://cdn.example.org/${name}`, language: 'en', label: name, format });

for (const { name, srt, webVTT, error, line } of vectors.cases) {
  test(`SRT vector: ${name}`, () => {
    if (error) assert.throws(() => srtToWebVTT(srt), { name: 'CaptionError', code: error, line: line ?? null });
    else assert.equal(srtToWebVTT(srt), webVTT);
  });
}

test('long runs of angle brackets stay linear', { timeout: 10_000 }, () => {
  const converted = srtToWebVTT(`00:00:01,000 --> 00:00:02,000\n${'<'.repeat(400_000)}>`);
  assert.ok(converted.endsWith('&lt;&lt;&gt;\n'));
});

test('the format comes from the sender, then from the file extension', () => {
  assert.equal(captionFormat({ url: address }), 'srt');
  assert.equal(captionFormat({ url: address, format: 'vtt' }), 'vtt');
  assert.equal(captionFormat({ url: 'https://cdn.example.org/EN.VTT', format: 'ttml' }), 'vtt');
  assert.equal(captionFormat({ url: 'https://cdn.example.org/captions?file=en.srt' }), null);
});

test('downloads without cookies or a referrer, and converts SRT', async () => {
  let request;
  const fetch = async (url, options) => {
    request = { url, ...options };
    return new Response('\ufeff1\r\n00:00:01,000 --> 00:00:02,000\r\nHé\r\n');
  };
  assert.equal(await fetchCaptions({ url: address }, { fetch }), 'WEBVTT\n\n00:00:01.000 --> 00:00:02.000\nHé\n');
  assert.equal(request.url, address);
  assert.equal(request.credentials, 'omit');
  assert.equal(request.referrerPolicy, 'no-referrer');
});

test('refuses error pages, oversized files and text that is not UTF-8', async () => {
  const refused = (body, options) =>
    assert.rejects(fetchCaptions(track('en.vtt'), { fetch: async () => new Response(body, options) }), (error) => {
      assert.ok(!error.message.includes('cdn.example.org'));
      return true;
    });
  await refused(vtt('Hi'), { status: 404 });
  await refused('<!doctype html><title>Sign in</title>');
  await refused(vtt('x'.repeat(MAX_CAPTION_BYTES)));
  await refused(new Uint8Array([...new TextEncoder().encode('WEBVTT\n\n'), 0xe9, 0x0a]));
});

function makeLoader() {
  const requests = [];
  const shown = [];
  const failures = [];
  const loader = new CaptionLoader({
    attach: (text, { label }) => {
      shown.push(label);
      return () => shown.splice(shown.indexOf(label), 1);
    },
    onFailure: () => failures.push(true),
    fetch: (url, { signal }) => new Promise((resolve, reject) => {
      signal.addEventListener('abort', () => reject(signal.reason));
      requests.push({ url, signal, resolve, reject });
    }),
  });
  return { loader, requests, shown, failures };
}

test('only the newest choice is shown, and replaced downloads fail silently', async () => {
  const { loader, requests, shown, failures } = makeLoader();
  const first = loader.show([track('en.vtt'), track('es.vtt')], 0);
  const second = loader.select(1);
  assert.ok(requests[0].signal.aborted);
  requests[1].resolve(new Response(vtt('Hola')));
  await Promise.all([first, second]);
  assert.deepEqual(shown, ['es.vtt']);
  await loader.select(null);
  assert.deepEqual([shown, failures, requests.length], [[], [], 2]);
});

test('a failed download is reported once, and choosing the track again retries it', async () => {
  const { loader, requests, shown, failures } = makeLoader();
  const first = loader.show([track('en.vtt')], 0);
  requests[0].reject(new TypeError('Failed to fetch'));
  await first;
  assert.deepEqual([shown, failures], [[], [true]]);
  const retry = loader.select(0);
  requests[1].resolve(new Response(vtt('Hi')));
  await retry;
  assert.deepEqual([shown, failures], [['en.vtt'], [true]]);
});
