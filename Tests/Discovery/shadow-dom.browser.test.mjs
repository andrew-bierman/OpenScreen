// Runs the production script in a real Chrome, because a DOM double cannot show what crosses a shadow boundary.
// Skipped without Chrome, except in CI. To choose a browser: CHROME=/path/to/chrome node --test Tests/Discovery/*.test.mjs
import {spawn, spawnSync} from 'node:child_process';
import {mkdtempSync, readFileSync, rmSync} from 'node:fs';
import http from 'node:http';
import path from 'node:path';
import test, {after, before} from 'node:test';
import assert from 'node:assert/strict';

const chromePath = process.env.CHROME ?? 'google-chrome';
const available = spawnSync(chromePath, ['--version']).status === 0;
const options = {skip: !available && !process.env.CI && 'Chrome is not installed', timeout: 60_000};
const read = file => readFileSync(new URL(`../../${file}`, import.meta.url));
const script = read('Apps/iOS/Resources/Discovery.js').toString();
const sample = read('Fixtures/media/sample.mp4');
const pages = new Map();
let server, origin, chrome, profile, debuggerURL;

// Chrome leads its own process group, so this also ends the helpers that write to its profile.
function killChrome() {
  try { process.kill(-chrome.pid, 'SIGKILL'); } catch {}
}

before(async () => {
  if (options.skip) return;
  server = http.createServer((request, response) => {
    const {pathname} = new URL(request.url, 'http://localhost');
    if (pathname.endsWith('.mp4')) return response.writeHead(200, {'Content-Type': 'video/mp4', 'Content-Length': sample.length}).end(sample);
    if (!pages.has(pathname)) return response.writeHead(404).end();
    response.writeHead(200, {'Content-Type': 'text/html; charset=utf-8'}).end(pages.get(pathname));
  });
  await new Promise(resolve => server.listen(0, '127.0.0.1', resolve));
  origin = `http://127.0.0.1:${server.address().port}`;
  profile = mkdtempSync(path.join(import.meta.dirname, '.chrome-'));
  chrome = spawn(chromePath, ['--headless=new', '--remote-debugging-port=0', `--user-data-dir=${profile}`,
    '--no-first-run', '--no-sandbox', 'about:blank'], {stdio: ['ignore', 'ignore', 'pipe'], detached: true});
  process.once('exit', killChrome);
  debuggerURL = await new Promise((resolve, reject) => {
    let log = '';
    chrome.stderr.on('data', chunk => {
      log += chunk;
      const match = /DevTools listening on ws:\/\/([^/]+)/.exec(log);
      if (match) resolve(`http://${match[1]}`);
    });
    chrome.on('error', reject);
    chrome.on('exit', () => reject(new Error(`Chrome exited early:\n${log}`)));
  });
});

after(async () => {
  if (chrome && chrome.exitCode === null) {
    const exited = new Promise(resolve => chrome.once('exit', resolve));
    killChrome();
    await exited;
  }
  server?.closeAllConnections();
  server?.close();
  // A helper can take a moment to go, and `maxRetries` would retry every nested folder in turn.
  for (let attempt = 1; profile; attempt++) {
    try {
      rmSync(profile, {recursive: true, force: true});
      break;
    } catch (error) {
      if (attempt === 20) throw error;
      await new Promise(resolve => setTimeout(resolve, 150));
    }
  }
});

async function open(name, html) {
  // Chrome delays an injected script until the page has a script of its own. WKWebView does not.
  pages.set(`/${name}`, `<!doctype html><title>Fixture</title><script>void 0</script>${html}`);
  const target = await (await fetch(`${debuggerURL}/json/new?about:blank`, {method: 'PUT'})).json();
  const socket = new WebSocket(target.webSocketDebuggerUrl);
  await new Promise((resolve, reject) => { socket.onopen = resolve; socket.onerror = reject; });
  const pending = new Map();
  let lastID = 0;
  socket.onmessage = ({data}) => { const message = JSON.parse(data); pending.get(message.id)?.(message); pending.delete(message.id); };
  const send = (method, params = {}) => new Promise((resolve, reject) => {
    pending.set(++lastID, ({error, result}) => (error ? reject(new Error(error.message)) : resolve(result)));
    socket.send(JSON.stringify({id: lastID, method, params}));
  });
  const evaluate = async expression => {
    const {result, exceptionDetails} = await send('Runtime.evaluate', {expression, returnByValue: true, awaitPromise: true});
    if (exceptionDetails) throw new Error(exceptionDetails.exception?.description ?? exceptionDetails.text);
    return result.value;
  };
  await send('Page.enable');
  await send('Page.addScriptToEvaluateOnNewDocument', {source:
    `window.reports = []; window.pageErrors = []; addEventListener('error', event => pageErrors.push(event.message));
    window.webkit = {messageHandlers: {discovery: {postMessage: m => reports.push(m)}}};\n${script}`});
  await send('Page.navigate', {url: `${origin}/${name}`});
  const until = async (what, expression) => {
    const deadline = Date.now() + 10_000;
    while (Date.now() < deadline) {
      if (await evaluate(expression)) return;
      await new Promise(resolve => setTimeout(resolve, 50));
    }
    assert.fail(`${what}: ${await evaluate('JSON.stringify({reports: window.reports, pageErrors: window.pageErrors})')}`);
  };
  // DOM reports only: Resource Timing also names an .mp4, and would hide a scan that never found the element.
  const found = file => until(`${file} is found in the DOM`,
    `window.reports?.some(m => m.source === 'DOM media' && m.url.endsWith(${JSON.stringify(file)}))`);
  return {evaluate, found, until, close: () => { socket.close(); return fetch(`${debuggerURL}/json/close/${target.id}`); }};
}

test('finds media and captions in open, closed and nested shadow roots', options, async () => {
  const page = await open('components', `<open-player></open-player><closed-player></closed-player><outer-player></outer-player><script>
    const player = (mode, html) => class extends HTMLElement {
      constructor() { super(); this.attachShadow({mode}).innerHTML = html; }
    };
    customElements.define('open-player', player('open', '<video src="/open.mp4"><track kind="captions" srclang="fr" label="Français" src="/fr.vtt?sig=1"></video>'));
    customElements.define('closed-player', player('closed', '<video><source src="/closed.mp4" type="video/mp4"></video>'));
    customElements.define('outer-player', player('open', '<inner-player></inner-player>'));
    customElements.define('inner-player', player('closed', '<video src="/nested.mp4"></video>'));
  </script>`);
  for (const file of ['/open.mp4', '/closed.mp4', '/nested.mp4']) await page.found(file);
  assert.deepEqual(await page.evaluate('reports.filter(m => m.subtitle).map(m => m.subtitle)'),
    [{url: `${origin}/fr.vtt?sig=1`, language: 'fr', label: 'Français'}]);
  assert.equal(await page.evaluate("document.querySelector('closed-player').shadowRoot"), null, 'a closed root stays closed to the page');
  await page.close();
});

test('finds media in shadow roots written in the HTML', options, async () => {
  const page = await open('declarative', `<div><template shadowrootmode="open">
    <section><template shadowrootmode="open"><video src="/declarative.mp4"></video></template></section></template></div>`);
  await page.found('/declarative.mp4');
  await page.close();
});

test('follows a source changed later, and ignores a player that is not on the page', options, async () => {
  const page = await open('changes', `<div id="host"></div><script>
    const root = host.attachShadow({mode: 'closed'});
    root.innerHTML = '<video src="/first.mp4"></video>';
    const detached = document.createElement('div');
    detached.attachShadow({mode: 'open'}).innerHTML = '<video src="/detached.mp4" preload="none"></video>';
  </script>`);
  await page.found('/first.mp4');
  await page.evaluate("root.querySelector('video').src = '/second.mp4'; 0");
  await page.found('/second.mp4');
  assert.equal(await page.evaluate("reports.some(m => m.url?.endsWith('/detached.mp4'))"), false);
  await page.evaluate('document.body.append(detached); 0');
  await page.found('/detached.mp4');
  await page.close();
});

test('reports browser-local and encrypted players inside a shadow root', options, async () => {
  const page = await open('limits', `<div id="host"></div><script>
    const video = document.createElement('video');
    host.attachShadow({mode: 'open'}).append(video);
    video.src = URL.createObjectURL(new MediaSource());
  </script>`);
  await page.until('blob limitation', "reports.some(m => /blob\\/MSE/.test(m.limitation))");
  await page.evaluate("video.dispatchEvent(new Event('encrypted')); 0");
  await page.until('encrypted limitation', 'reports.some(m => /Encrypted/.test(m.limitation))');
  await page.close();
});

test('a player created before thousands of other roots is still found once it loads', options, async () => {
  const page = await open('flood', `<div id="host"></div><script>
    const video = document.createElement('video');
    host.attachShadow({mode: 'open'}).append(video);
    const flood = document.createDocumentFragment();
    for (let i = 0; i < 2500; i++) {
      const element = document.createElement('span');
      element.attachShadow({mode: 'open'}).innerHTML = '<b></b>';
      flood.append(element);
    }
    document.body.append(flood);
    video.src = '/late.mp4';
  </script>`);
  await page.found('/late.mp4');
  await page.evaluate('reports.length = 0; __openScreenDiscovery.rescan(); __openScreenDiscovery.rescan(); 0');
  await page.found('/late.mp4');
  await page.close();
});
