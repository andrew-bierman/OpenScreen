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

const CAPTIONS = {
  '/en.srt': '1\r\n00:00:00,000 --> 00:20:00,000\r\n<font color="red">Fixture</font> & <i>SRT</i>\r\n',
  '/es.vtt': 'WEBVTT\n\n00:00.000 --> 20:00.000\nSubtítulo\n',
};

/** Another origin, like the caption hosts that real pages use. */
function serveCaptions(request, response) {
  const body = CAPTIONS[request.url];
  response.writeHead(body ? 200 : 404, { 'Access-Control-Allow-Origin': '*' }).end(body);
}

function startChrome() {
  fs.rmSync(profile, { recursive: true, force: true });
  const chrome = spawn(process.env.CHROME ?? 'google-chrome', [
    '--headless=new',
    '--remote-debugging-port=0',
    `--user-data-dir=${profile}`,
    '--no-first-run',
    '--no-sandbox',
    // What a viewer's browser does before anyone clicks.
    '--autoplay-policy=document-user-activation-required',
    'about:blank',
  ], {
    detached: process.platform !== 'win32',
  });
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

async function stopChrome(chrome, send) {
  chrome.removeAllListeners('exit');
  const exited = chrome.exitCode !== null || chrome.signalCode !== null
    ? Promise.resolve()
    : new Promise((resolve) => chrome.once('exit', resolve));
  const killGroup = (signal) => {
    try {
      if (process.platform !== 'win32' && chrome.pid) {
        process.kill(-chrome.pid, signal);
      } else {
        chrome.kill(signal);
      }
    } catch (error) {
      if (error?.code !== 'ESRCH') throw error;
    }
  };
  if (send) {
    try {
      await Promise.race([
        send('Browser.close'),
        new Promise((resolve) => setTimeout(resolve, 1_500)),
      ]);
    } catch {
      // Ignore CDP disconnect errors while shutting down.
    }
  }
  killGroup('SIGTERM');
  const exitedGracefully = await Promise.race([
    exited.then(() => true),
    new Promise((resolve) => setTimeout(() => resolve(false), 3_000)),
  ]);
  if (!exitedGracefully) {
    killGroup('SIGKILL');
    await Promise.race([exited, new Promise((resolve) => setTimeout(resolve, 1_000))]);
  }
}

async function removeProfile(dir) {
  // Chrome helper subprocesses on Linux can briefly flush files in Default/ while exiting.
  for (let attempt = 0; attempt < 20; attempt += 1) {
    try {
      fs.rmSync(dir, { recursive: true, force: true });
      return;
    } catch (error) {
      if (attempt === 19 || !['ENOTEMPTY', 'EBUSY', 'EPERM'].includes(error?.code)) {
        throw error;
      }
      await new Promise((resolve) => setTimeout(resolve, 150));
    }
  }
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
  const close = () => {
    try {
      socket.close();
    } catch {
      // Ignore already-closed WebSocket.
    }
  };
  return { send, evaluate, close };
}

const server = http.createServer(serve);
await new Promise((resolve) => server.listen(0, '127.0.0.1', resolve));
const origin = `http://127.0.0.1:${server.address().port}`;
const media = (name) => `${origin}/Fixtures/media/${name}`;
const captionServer = http.createServer(serveCaptions);
await new Promise((resolve) => captionServer.listen(0, '127.0.0.1', resolve));
const caption = (name) => `http://127.0.0.1:${captionServer.address().port}/${name}`;
const { chrome, port } = startChrome();
let page;

try {
  page = await openPage(await port, `${origin}/WebReceiver/index.html`);
  const { send, evaluate } = page;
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

  // The text of the cue on screen, or null when no caption is showing.
  const shownCaption = `(() => {
    const track = document.querySelector('#primary-video track')?.track;
    return track?.mode === 'showing' ? track.activeCues?.[0]?.text ?? null : null;
  })()`;
  const untilCaption = async (what, expected) => {
    const deadline = Date.now() + 20_000;
    let last;
    while (Date.now() < deadline) {
      last = await evaluate(shownCaption);
      if (last === expected) {
        console.log(`ok - ${what}`);
        return;
      }
      await new Promise((resolve) => setTimeout(resolve, 100));
    }
    throw new Error(`Timed out: ${what}\nLast caption: ${JSON.stringify(last)}`);
  };

  const subtitles = [
    { url: caption('en.srt'), language: 'en', label: 'English', format: 'srt' },
    { url: caption('es.vtt'), language: 'es', label: 'Español', format: 'vtt' },
    { url: caption('missing.vtt'), language: 'fr', label: 'Français', format: 'vtt' },
  ];
  await command({ load: { _0: media('vod.m3u8'), title: 'HLS', subtitles } });
  await until('HLS plays muted while the browser blocks sound', (s) =>
    s.phase === 'Playing' && s.position > 0.5 && /blocked sound/.test(s.message));
  const click = { x: 5, y: 5, button: 'left', clickCount: 1 };
  await send('Input.dispatchMouseEvent', { ...click, type: 'mousePressed' });
  await send('Input.dispatchMouseEvent', { ...click, type: 'mouseReleased' });
  await until('a click turns sound on', (s) => s.phase === 'Playing' && !s.message);
  assert.equal(await evaluate("document.getElementById('primary-video').muted"), false);

  const srtText = 'Fixture &amp; <i>SRT</i>';
  await untilCaption('SRT captions from another origin show over HLS', srtText);
  const { currentID: itemID } = await status();
  await command({ selectSubtitle: { _0: 1, itemID } });
  await untilCaption('another caption track replaces the first', 'Subtítulo');
  await command({ selectSubtitle: { _0: 2, itemID } });
  await until('a caption track that cannot load is reported while the video plays', (s) =>
    s.phase === 'Playing' && /could not load these captions/.test(s.message));
  await command({ selectSubtitle: { itemID } });
  await until('turning captions off clears the report', (s) => !s.message && s.selectedSubtitle === undefined);
  assert.equal(await evaluate("document.querySelectorAll('#primary-video track').length"), 0);
  await command({ retryCurrent: {} });
  await untilCaption('captions return when HLS is loaded again', srtText);
  await until('HLS plays again', (s) => s.phase === 'Playing' && s.duration > 1);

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
  await stopChrome(chrome, page?.send);
  page?.close();
  server.close();
  captionServer.close();
  await removeProfile(profile);
}
