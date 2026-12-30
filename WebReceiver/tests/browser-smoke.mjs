/**
 * Plays the repository's own media in a real Chrome through the shipped page. Needs Node 22+ and Chrome:
 *   CHROME=google-chrome node WebReceiver/tests/browser-smoke.mjs
 * Not named `*.test.mjs`, so the unit test glob does not pick it up.
 */
import assert from 'node:assert/strict';
import { spawn } from 'node:child_process';
import fs from 'node:fs';
import http from 'node:http';
import path from 'node:path';
import { fileURLToPath } from 'node:url';

const root = path.resolve(path.dirname(fileURLToPath(import.meta.url)), '..', '..');
const profile = path.join(root, 'WebReceiver', '.chrome-smoke');
const TYPES = {
  '.html': 'text/html',
  '.mjs': 'text/javascript',
  '.mp4': 'video/mp4',
  '.m3u8': 'application/vnd.apple.mpegurl',
  '.ts': 'video/mp2t',
  '.vtt': 'text/vtt',
};

function serve(request, response) {
  const { pathname } = new URL(request.url, 'http://localhost');
  const file = path.join(root, path.normalize(pathname));
  if (!file.startsWith(root + path.sep) || !fs.statSync(file, { throwIfNoEntry: false })?.isFile()) {
    response.writeHead(404).end();
    return;
  }
  const body = fs.readFileSync(file);
  const headers = { 'Content-Type': TYPES[path.extname(file)] ?? 'application/octet-stream', 'Accept-Ranges': 'bytes' };
  const range = /^bytes=(\d+)-(\d*)$/.exec(request.headers.range ?? '');
  if (!range) {
    response.writeHead(200, { ...headers, 'Content-Length': body.length }).end(body);
    return;
  }
  const start = Number(range[1]);
  const end = range[2] ? Math.min(Number(range[2]), body.length - 1) : body.length - 1;
  response
    .writeHead(206, { ...headers, 'Content-Length': end - start + 1, 'Content-Range': `bytes ${start}-${end}/${body.length}` })
    .end(body.subarray(start, end + 1));
}

function startChrome() {
  const chrome = spawn(process.env.CHROME ?? 'google-chrome', [
    '--headless=new',
    '--remote-debugging-port=0',
    `--user-data-dir=${profile}`,
    '--no-first-run',
    '--no-sandbox',
    // What a viewer's browser does before anyone clicks.
    '--autoplay-policy=document-user-activation-required',
    'about:blank',
  ]);
  const port = new Promise((resolve, reject) => {
    let log = '';
    chrome.stderr.on('data', (chunk) => {
      log += chunk;
      const match = /DevTools listening on ws:\/\/127\.0\.0\.1:(\d+)/.exec(log);
      if (match) resolve(match[1]);
    });
    chrome.on('error', reject);
    chrome.on('exit', () => reject(new Error(`Chrome exited early:\n${log}`)));
  });
  return { chrome, port };
}

async function openPage(port, url) {
  const target = await (await fetch(`http://127.0.0.1:${port}/json/new?${encodeURIComponent(url)}`, { method: 'PUT' })).json();
  const socket = new WebSocket(target.webSocketDebuggerUrl);
  await new Promise((resolve, reject) => {
    socket.addEventListener('open', resolve);
    socket.addEventListener('error', reject);
  });
  const pending = new Map();
  let lastId = 0;
  socket.addEventListener('message', ({ data }) => {
    const message = JSON.parse(data);
    pending.get(message.id)?.(message);
    pending.delete(message.id);
  });
  const send = (method, params = {}) => new Promise((resolve, reject) => {
    lastId += 1;
    pending.set(lastId, ({ error, result }) => (error ? reject(new Error(error.message)) : resolve(result)));
    socket.send(JSON.stringify({ id: lastId, method, params }));
  });
  const evaluate = async (expression) => {
    const { result, exceptionDetails } = await send('Runtime.evaluate', { expression, returnByValue: true });
    if (exceptionDetails) throw new Error(exceptionDetails.exception?.description ?? exceptionDetails.text);
    return result.value;
  };
  return { send, evaluate };
}

const server = http.createServer(serve);
await new Promise((resolve) => server.listen(0, '127.0.0.1', resolve));
const origin = `http://127.0.0.1:${server.address().port}`;
const media = (name) => `${origin}/Fixtures/media/${name}`;
const { chrome, port } = startChrome();

try {
  const { send, evaluate } = await openPage(await port, `${origin}/WebReceiver/index.html`);
  const status = () => evaluate('globalThis.__openscreenReceiver?.getStatus()');
  const command = (value) => evaluate(`__openscreenReceiver.dispatchCommand(${JSON.stringify(value)})`);
  const until = async (what, check) => {
    const deadline = Date.now() + 20_000;
    let last;
    while (Date.now() < deadline) {
      last = await status();
      if (last && check(last)) {
        console.log(`ok - ${what}`);
        return last;
      }
      await new Promise((resolve) => setTimeout(resolve, 100));
    }
    throw new Error(`Timed out: ${what}\n${JSON.stringify(last, null, 2)}`);
  };

  await until('the page starts idle and offers Multiview', (s) => s.phase === 'Idle' && s.multiviewLimit === 4);
  assert.equal(await evaluate('Hls.isSupported()'), true, 'hls.js must pass its integrity check');

  await command({ load: { _0: media('vod.m3u8'), title: 'HLS' } });
  await until('HLS plays muted while the browser blocks sound', (s) =>
    s.phase === 'Playing' && s.position > 0.5 && /blocked sound/.test(s.message));
  const click = { x: 5, y: 5, button: 'left', clickCount: 1 };
  await send('Input.dispatchMouseEvent', { ...click, type: 'mousePressed' });
  await send('Input.dispatchMouseEvent', { ...click, type: 'mouseReleased' });
  await until('a click turns sound on', (s) => s.phase === 'Playing' && !s.message);
  assert.equal(await evaluate("document.getElementById('primary-video').muted"), false);

  const { duration } = await status();
  await command({ enqueue: { _0: media('sample.mp4'), title: 'MP4' } });
  await command({ seek: { _0: duration - 1 } });
  await until('the queue advances when an item ends', (s) => s.currentTitle === 'MP4' && s.phase === 'Playing');

  await command({ addView: { _0: media('sample.mp4?tile=1'), title: 'Tile 1' } });
  await command({ addView: { _0: media('sample.mp4?tile=2'), title: 'Tile 2' } });
  await until('every Multiview tile plays at once', (s) =>
    s.tiles?.length === 3 && s.tiles.every((tile) => tile.phase === 'Playing'));
  assert.deepEqual(
    await evaluate("[...document.querySelectorAll('video')].map((video) => video.muted)"),
    [false, true, true],
  );

  await command({ exitMultiview: {} });
  assert.equal(await evaluate("document.querySelectorAll('video').length"), 1);
  await until('the queue item survives Multiview and plays to its end', (s) => s.currentTitle === 'MP4' && s.phase === 'Ended');

  await command({ load: { _0: media('missing.mp4'), title: 'Missing' } });
  await until('a missing source is reported', (s) => s.phase === 'Failed' && s.message);
} finally {
  chrome.removeAllListeners('exit');
  const exited = new Promise((resolve) => chrome.on('exit', resolve));
  if (chrome.kill()) await exited;
  server.close();
  fs.rmSync(profile, { recursive: true, force: true, maxRetries: 5, retryDelay: 200 });
}
