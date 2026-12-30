// Execute the production script with a minimal browser boundary, not a discovery rewrite.
// Real WebKit, network and content-blocking acceptance remain Apple integration tests.
import { readFileSync } from 'node:fs';
import vm from 'node:vm';
import test from 'node:test';
import assert from 'node:assert/strict';
const script = readFileSync(new URL('../../Apps/iOS/Resources/Discovery.js', import.meta.url), 'utf8');
const media = src => ({src, getAttribute: () => src});
function browser(nodes = [], {scope = '__NAVIGATION_SCOPE__', receive = () => {}, useMicrotasks = false, useRAF = false} = {}) {
  const messages = [], events = {}, windowEvents = {}, timers = [], microtasks = [], rafs = [];
  let mutation, timing, queryCount = 0;
  const document = {baseURI: 'https://fixture.test/path/', title: 'Fixture',
    querySelectorAll: () => { queryCount++; return nodes; }, addEventListener: (name, fn) => { events[name] = fn; }};
  const window = {frames: [], parent: {}, webkit: {messageHandlers: {discovery: {postMessage: m => { messages.push(m); receive(m); }}}},
    fetch: async response => response, addEventListener: (name, fn) => { windowEvents[name] = fn; }};
  class XHR {
    open() {}
    addEventListener(name, fn) { if (name === 'load') this._onload = fn; }
    getResponseHeader(name) { return name.toLowerCase() === 'content-type' ? (this._contentType ?? '') : null; }
  }
  const globals = {window, document, location: {href: document.baseURI}, URL,
    XMLHttpRequest: XHR, MutationObserver: class { constructor(fn) { mutation = fn; } observe() {} },
    PerformanceObserver: class { constructor(fn) { timing = fn; } observe() {} },
    performance: {getEntriesByType: () => []}, setTimeout: fn => timers.push(fn)};
  if (useMicrotasks) globals.queueMicrotask = fn => microtasks.push(fn);
  if (useRAF) globals.requestAnimationFrame = fn => rafs.push(fn);
  vm.runInNewContext(script.replaceAll('__NAVIGATION_SCOPE__', scope), globals);
  return {window, messages, events, windowEvents, nodes, timers, microtasks, rafs,
    get queryCount() { return queryCount; },
    mutate() { mutation(); },
    flushMicrotasks() { while (microtasks.length) microtasks.shift()(); },
    flushRAF() { while (rafs.length) rafs.shift()(); },
    flush() {
      while (microtasks.length) microtasks.shift()();
      while (rafs.length) rafs.shift()();
      while (timers.length) timers.shift()();
    },
    timing(urls) { timing({getEntries: () => urls.map(name => ({name}))}); },
    xhr(responseURL, contentType = '', status = 200) {
      const req = new XHR(); req.open('GET', responseURL);
      req.responseURL = responseURL; req._contentType = contentType; req.status = status;
      req._onload?.();
    }};
}

test('relative URLs resolve and signed identities remain distinct without token rewriting', () => {
  const b = browser([media('../a.mp4?token=a%2Fb&x=1'), media('../a.mp4?token=a%2Fb&x=1'), media('../a.mp4?token=b')]);
  assert.deepEqual(b.messages.map(m => m.url), ['https://fixture.test/a.mp4?token=a%2Fb&x=1', 'https://fixture.test/a.mp4?token=b']);
  assert.ok(b.messages.every(m => m.scope === '__NAVIGATION_SCOPE__'));
});
test('dynamic mutation batches scans and emits newly inserted media', () => {
  const b = browser(); b.nodes.push(media('new.m3u8')); b.mutate(); b.mutate();
  assert.equal(b.messages.length, 0); b.flush(); assert.equal(b.messages.length, 1);
});
test('unsupported schemes and malformed URLs are not cast candidates', () => {
  const b = browser(['data:video/mp4,test', 'file:///test.mp4', 'javascript:alert(1)', 'http://[', 'blob:https://fixture.test/id'].map(media));
  assert.equal(b.messages.filter(m => m.url).length, 0);
  assert.equal(b.messages.filter(m => m.limitation).length, 1);
});
test('blob-heavy pages and repeated encrypted events emit each limitation once per document', () => {
  const b = browser(Array.from({length: 500}, (_, i) => media(`blob:https://fixture.test/${i}`)));
  for (let i = 0; i < 50; i++) { b.events.encrypted(); b.mutate(); b.flush(); }
  assert.equal(b.messages.length, 2);
});
test('explicit rescans replay limitations for native reconciliation and rediscover valid media', () => {
  const b = browser([media('blob:https://fixture.test/id'), media('a.mp4')]);
  for (let i = 0; i < 10; i++) b.window.__openScreenDiscovery.rescan();
  assert.equal(b.messages.filter(m => m.limitation).length, 11);
  assert.equal(b.messages.filter(m => m.url).length, 11);
});
test('candidate report budget remains bounded and a deliberate rescan resets it', () => {
  const b = browser(Array.from({length: 600}, (_, i) => media(`${i}.mp4`)));
  assert.equal(b.messages.length, 160);
  b.window.__openScreenDiscovery.rescan(); assert.equal(b.messages.length, 320);
});
test('fetch MIME hint discovers extensionless media and preserves the original response', async () => {
  const b = browser();
  const response = {url: 'https://fixture.test/stream?token=x', headers: {get: () => 'application/vnd.apple.mpegurl'}};
  assert.equal(await b.window.fetch(response), response);
  assert.equal(b.messages[0].url, response.url);
});
test('resource timing ignores ordinary requests and recognizes case-insensitive media extensions', () => {
  const b = browser(); b.timing(['https://fixture.test/ad.js', 'https://fixture.test/a.M3U8?x=1']);
  assert.deepEqual(b.messages.map(m => m.url), ['https://fixture.test/a.M3U8?x=1']);
});
test('unrelated window messages cannot trigger parent rescan', () => {
  const b = browser([media('a.mp4')]);
  b.windowEvents.message({data: 'openscreen-rescan', source: {}}); assert.equal(b.messages.length, 1);
  b.windowEvents.message({data: 'openscreen-rescan', source: b.window.parent}); assert.equal(b.messages.length, 2);
});
test('limitation flood does not prevent a later playable source', () => {
  const b = browser([media('blob:https://fixture.test/id')]);
  for (let i = 0; i < 200; i++) b.events.encrypted();
  b.nodes.push(media('recovered.mp4')); b.mutate(); b.flush();
  assert.equal(b.messages.filter(m => m.url)[0].url, 'https://fixture.test/path/recovered.mp4');
  assert.equal(b.messages.filter(m => m.limitation).length, 2);
});
test('rescan restores encrypted warning and a new document gets fresh limitation state', () => {
  const b = browser(); b.events.encrypted(); b.window.__openScreenDiscovery.rescan();
  assert.equal(b.messages.length, 2);
  assert.equal(b.messages[0].limitation, b.messages[1].limitation);
  const next = browser(); next.events.encrypted(); assert.equal(next.messages.length, 1);
});

test('native reset can recover warnings without another media event', () => {
  // Model only the native scope guard and display reset; actual WK ordering is an Apple gate.
  let displayed;
  const b = browser([media('blob:https://fixture.test/id')], {scope: 'document-a', receive: m => {
    if (m.scope === 'document-a' && m.limitation) displayed = m.limitation;
  }});
  b.events.encrypted();
  const expected = displayed;
  displayed = undefined;
  b.window.__openScreenDiscovery.rescan();
  assert.equal(displayed, expected);
  assert.equal(b.messages.length, 4);
});
test('new navigation gets fresh warnings while old document messages retain their old scope', () => {
  let activeScope = 'document-a';
  const accepted = [];
  const receive = m => { if (m.scope === activeScope) accepted.push(m); };
  const old = browser([media('blob:https://fixture.test/id')], {scope: activeScope, receive});
  assert.equal(accepted.length, 1);
  activeScope = 'document-b';
  const next = browser([media('blob:https://fixture.test/id')], {scope: activeScope, receive});
  old.events.encrypted(); old.window.__openScreenDiscovery.rescan();
  assert.equal(accepted.length, 2);
  next.events.encrypted();
  assert.equal(accepted.length, 3);
  assert.equal(accepted.at(-1).scope, 'document-b');
});
test('frame-local warning state does not suppress a sibling frame with the same navigation scope', () => {
  const first = browser([media('blob:https://fixture.test/one')], {scope: 'shared-navigation'});
  const second = browser([media('blob:https://fixture.test/two')], {scope: 'shared-navigation'});
  for (let i = 0; i < 20; i++) { first.events.play(); second.events.loadedmetadata(); }
  first.flush(); second.flush();
  assert.equal(first.messages.length, 1); assert.equal(second.messages.length, 1);
});
test('repeated media events still discover changed sources after warnings', () => {
  const b = browser([media('blob:https://fixture.test/id')]);
  b.events.encrypted();
  b.nodes[0] = media('stream.m3u8?token=first');
  b.events.loadedmetadata(); b.flush();
  b.events.play(); b.flush(); // Same source remains deduplicated.
  b.nodes[0] = media('stream.m3u8?token=refreshed');
  b.events.durationchange(); b.flush();
  assert.deepEqual(b.messages.filter(m => m.url).map(m => m.url), [
    'https://fixture.test/path/stream.m3u8?token=first',
    'https://fixture.test/path/stream.m3u8?token=refreshed'
  ]);
  assert.equal(b.messages.filter(m => m.limitation).length, 2);
});
test('warnings do not consume the candidate budget and repeated events do not reopen either budget', () => {
  const b = browser([media('blob:https://fixture.test/id')]);
  b.events.encrypted();
  b.nodes.splice(0, 1, ...Array.from({length: 500}, (_, i) => media(`${i}.mp4`)));
  for (let i = 0; i < 20; i++) { b.events.encrypted(); b.mutate(); b.flush(); }
  assert.equal(b.messages.filter(m => m.url).length, 160);
  assert.equal(b.messages.filter(m => m.limitation).length, 2);
  b.window.__openScreenDiscovery.rescan();
  assert.equal(b.messages.length, 324);
});
test('resource timing does not mistake query or fragment media references for media paths', () => {
  const b = browser();
  b.timing(['https://fixture.test/track?next=movie.mp4', 'https://fixture.test/page#movie.m3u8', 'https://fixture.test/video.MP4?token=abc']);
  assert.deepEqual(b.messages.map(m => m.url), ['https://fixture.test/video.MP4?token=abc']);
});

test('empty or whitespace src attributes and opaque fetch responses do not emit the page URL', async () => {
  const b = browser([
    media(''),
    media('   '),
    {src: 'https://fixture.test/path/', getAttribute: () => '', type: 'video/mp4'},
    {src: 'https://fixture.test/path/', getAttribute: () => '   ', type: 'video/mp4'},
    {src: '/stream/extensionless?format=hls&token=a%2Fb', getAttribute: () => '/stream/extensionless?format=hls&token=a%2Fb', type: 'application/vnd.apple.mpegurl'}
  ]);
  await b.window.fetch({url: '', status: 0, headers: {get: () => 'video/mp4'}});
  await b.window.fetch({url: '   ', status: 200, headers: {get: () => 'application/vnd.apple.mpegurl'}});
  assert.deepEqual(b.messages.map(m => ({url: m.url, type: m.type})), [
    {url: 'https://fixture.test/stream/extensionless?format=hls&token=a%2Fb', type: 'application/vnd.apple.mpegurl'}
  ]);
});

test('srcObject MSE or MediaStream emits browser-local limitation once and takes precedence over stale src', () => {
  const b = browser([
    {src: '', getAttribute: () => null, srcObject: {}},
    {src: 'https://fixture.test/stale.mp4', getAttribute: () => 'https://fixture.test/stale.mp4', srcObject: {}}
  ]);
  b.mutate(); b.flush();
  assert.equal(b.messages.filter(m => m.url).length, 0);
  assert.equal(b.messages.filter(m => m.limitation).length, 1);
  assert.match(b.messages[0].limitation, /blob\/MSE/);
});

test('fetch and XHR ignore HTTP error responses and discover extensionless MIME hints', async () => {
  const b = browser();
  await b.window.fetch({url: 'https://fixture.test/expiring.mp4?exp=0', status: 403, headers: {get: () => 'video/mp4'}});
  b.xhr('https://fixture.test/expired-stream', 'application/vnd.apple.mpegurl', 403);
  assert.equal(b.messages.length, 0);

  await b.window.fetch({url: 'https://fixture.test/stream/extensionless?format=dash&sig=a%2Fb', status: 200, headers: {get: () => 'application/dash+xml'}});
  b.xhr('https://fixture.test/stream/extensionless?format=hls&sig=x%3Dy', 'application/vnd.apple.mpegurl; charset=utf-8', 200);
  assert.deepEqual(b.messages.map(m => ({url: m.url, source: m.source, type: m.type})), [
    {url: 'https://fixture.test/stream/extensionless?format=dash&sig=a%2Fb', source: 'Fetch response hint', type: 'application/dash+xml'},
    {url: 'https://fixture.test/stream/extensionless?format=hls&sig=x%3Dy', source: 'XHR response hint', type: 'application/vnd.apple.mpegurl; charset=utf-8'}
  ]);
});

test('network hints with blob URLs trigger local limitation without emitting a candidate', async () => {
  const b = browser();
  await b.window.fetch({url: 'blob:https://fixture.test/segment-buffer', status: 200, headers: {get: () => 'video/mp4'}});
  b.xhr('blob:https://fixture.test/another-buffer', 'application/vnd.apple.mpegurl', 200);
  assert.equal(b.messages.filter(m => m.url).length, 0);
  assert.equal(b.messages.filter(m => m.limitation).length, 1);
});

test('rescan continues notifying sibling frames if one frame postMessage throws', () => {
  const b = browser([media('a.mp4')]);
  const notified = [];
  b.window.frames.push(
    {postMessage() { throw new Error('detached'); }},
    {postMessage(msg, target) { notified.push([msg, target]); }}
  );
  b.window.__openScreenDiscovery.rescan();
  assert.deepEqual(notified, [['openscreen-rescan', '*']]);
});

test('subtitle and caption tracks are reported with the signed URL intact', () => {
  const track = (src, kind, srclang, label) => ({
    src, kind, srclang, label,
    getAttribute: name => (name === 'src' ? src : name === 'srclang' ? srclang : name === 'label' ? label : null)
  });
  const b = browser([
    media('film.mp4'),
    track('captions.vtt?token=secret', 'subtitles', 'en', 'English'),
    track('notes.srt', 'metadata', 'en', 'Notes'),
    track('javascript:alert(1)', 'captions', 'en', 'Bad')
  ]);
  assert.deepEqual(b.messages.filter(m => m.subtitle).map(m => ({
    url: m.subtitle.url,
    language: m.subtitle.language,
    label: m.subtitle.label
  })), [{
    url: 'https://fixture.test/path/captions.vtt?token=secret',
    language: 'en',
    label: 'English'
  }]);
});

test('persisted pageshow restores discovery via rescan without duplicating non-persisted loads', () => {
  const b = browser([media('cached.mp4')]);
  assert.equal(b.messages.length, 1);
  b.windowEvents.pageshow({persisted: false});
  assert.equal(b.messages.length, 1);
  b.windowEvents.pageshow({persisted: true});
  assert.equal(b.messages.length, 2);
  assert.equal(b.messages[1].url, 'https://fixture.test/path/cached.mp4');
});

test('stream segments fetched by a player are not sources and cannot exhaust the report budget', async () => {
  const b = browser();
  for (let i = 0; i < 300; i++) {
    await b.window.fetch({url: `https://fixture.test/live/seg-${i}.ts?sig=${i}`, status: 200, headers: {get: () => 'video/mp2t'}});
    await b.window.fetch({url: `https://fixture.test/live/frag-${i}.m4s`, status: 200, headers: {get: () => 'video/mp4'}});
    await b.window.fetch({url: `https://fixture.test/live/chunk-${i}`, status: 200, headers: {get: () => 'video/MP2T'}});
    b.xhr(`https://fixture.test/live/xhr-${i}.ts`, 'video/mp2t');
  }
  assert.equal(b.messages.length, 0);
  // The playlist that arrives after the segments, and an extensionless progressive file, are still found.
  await b.window.fetch({url: 'https://fixture.test/live/next/master.m3u8', status: 200, headers: {get: () => 'application/vnd.apple.mpegurl'}});
  await b.window.fetch({url: 'https://fixture.test/stream/extensionless?token=x', status: 200, headers: {get: () => 'video/mp4'}});
  assert.deepEqual(b.messages.map(m => m.url), [
    'https://fixture.test/live/next/master.m3u8',
    'https://fixture.test/stream/extensionless?token=x'
  ]);
});

test('a failing report never changes what the page receives from its own fetch', async () => {
  const b = browser([], {receive: () => { throw new Error('message handler is gone'); }});
  const response = {url: 'https://fixture.test/stream.m3u8', status: 200, headers: {get: () => 'application/vnd.apple.mpegurl'}};
  assert.equal(await b.window.fetch(response), response);
});

test('mutation bursts coalesce via microtask and RAF before scheduling a single scan', () => {
  for (const options of [{useMicrotasks: true}, {useRAF: true}]) {
    const b = browser([], options);
    const initialQueries = b.queryCount;
    const queue = options.useMicrotasks ? b.microtasks : b.rafs;

    b.nodes.push(media('burst-1.m3u8'));
    for (let i = 0; i < 500; i++) b.mutate();

    assert.equal(queue.length, 1);
    assert.equal(b.timers.length, 0);
    assert.equal(b.queryCount, initialQueries);

    if (options.useMicrotasks) b.flushMicrotasks();
    else b.flushRAF();

    assert.equal(b.timers.length, 1);
    assert.equal(b.messages.length, 0);

    // Additional mutations while a timer is already pending do not queue another microtask/RAF or timer.
    for (let i = 0; i < 100; i++) b.mutate();
    assert.equal(queue.length, 0);
    assert.equal(b.timers.length, 1);

    b.flush();
    assert.deepEqual(b.messages.map(m => m.url), ['https://fixture.test/path/burst-1.m3u8']);

    // A subsequent burst after flush schedules a fresh scan and discovers newly added media.
    b.nodes.push(media('burst-2.mp4'));
    for (let i = 0; i < 50; i++) b.mutate();
    assert.equal(queue.length, 1);
    b.flush();
    assert.deepEqual(b.messages.map(m => m.url), [
      'https://fixture.test/path/burst-1.m3u8',
      'https://fixture.test/path/burst-2.mp4'
    ]);
  }
});

test('network hints discover fetched, XHR, and resource-timed VTT/SRT subtitles without query false positives', async () => {
  const track = (src, kind, srclang, label) => ({
    src, kind, srclang, label,
    getAttribute: name => (name === 'src' ? src : name === 'srclang' ? srclang : name === 'label' ? label : null)
  });
  const b = browser([track('dom-en.vtt?sig=1', 'subtitles', 'en', 'English CC')]);

  // Re-fetching the DOM track must deduplicate without overwriting the DOM label.
  await b.window.fetch({url: 'https://fixture.test/path/dom-en.vtt?sig=1', status: 200, headers: {get: () => 'text/vtt'}});
  // HTTP error responses and query/fragment-only mentions are ignored.
  await b.window.fetch({url: 'https://fixture.test/subs/expired.vtt', status: 403, headers: {get: () => 'text/vtt'}});
  b.timing([
    'https://fixture.test/beacon?ref=captions.vtt',
    'https://fixture.test/page#captions.srt',
    'https://fixture.test/subs/spanish_cc.VTT?token=a%2Fb'
  ]);
  await b.window.fetch({url: 'https://fixture.test/subs/french-subs.vtt?sig=xyz', status: 200, headers: {get: () => 'text/vtt; charset=utf-8'}});
  b.xhr('https://fixture.test/subs/german%20track.srt?exp=9', 'application/x-subrip', 200);

  assert.deepEqual(b.messages.filter(m => m.subtitle).map(m => ({
    url: m.subtitle.url,
    language: m.subtitle.language,
    label: m.subtitle.label
  })), [
    {url: 'https://fixture.test/path/dom-en.vtt?sig=1', language: 'en', label: 'English CC'},
    {url: 'https://fixture.test/subs/spanish_cc.VTT?token=a%2Fb', language: 'en', label: 'spanish cc'},
    {url: 'https://fixture.test/subs/french-subs.vtt?sig=xyz', language: 'en', label: 'french subs'},
    {url: 'https://fixture.test/subs/german%20track.srt?exp=9', language: 'en', label: 'german track'}
  ]);
});

test('saturated budgets skip redundant DOM scans on mutations until rescan resets them', async () => {
  const nodes = [
    media('blob:https://fixture.test/local'),
    ...Array.from({length: 165}, (_, i) => media(`video-${i}.mp4`))
  ];
  const b = browser(nodes);
  for (let i = 0; i < 40; i++) {
    await b.window.fetch({url: `https://fixture.test/subs/t-${i}.vtt`, status: 200, headers: {get: () => 'text/vtt'}});
  }
  assert.equal(b.messages.filter(m => m.url).length, 160);
  assert.equal(b.messages.filter(m => m.subtitle).length, 32);
  assert.equal(b.messages.filter(m => m.limitation).length, 1);

  const queriesBeforeMutations = b.queryCount;
  for (let i = 0; i < 20; i++) {
    b.mutate();
    b.events.play();
    b.flush();
  }
  assert.equal(b.queryCount, queriesBeforeMutations);

  // Explicit rescan clears budgets and resumes DOM scanning.
  b.window.__openScreenDiscovery.rescan();
  assert.ok(b.queryCount > queriesBeforeMutations);
  assert.equal(b.messages.filter(m => m.url).length, 320);
});
