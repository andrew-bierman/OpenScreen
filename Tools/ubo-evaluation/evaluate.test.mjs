import { test } from 'node:test';
import assert from 'node:assert/strict';
import { readFile } from 'node:fs/promises';
import { StaticNetFilteringEngine } from '@gorhill/ubo-core';

// These URLs name owned local fixture routes; matching performs no network IO.
const originURL = 'http://127.0.0.1:8765/production-protection';
const request = (path, type = 'script') => ({ originURL, url: `http://127.0.0.1:8765${path}`, type });
const engine = await StaticNetFilteringEngine.create();

// The upstream API is a singleton. Keep list replacement and matching sequential.
test('empty baseline, synthetic semantics, and pinned production-list behavior', async t => {
    await t.test('empty engine does not block fixture ad route', async () => {
        await engine.useLists([]);
        assert.equal(engine.matchRequest(request('/vendor/doubleclick.min.js')), 0);
    });
    await t.test('real engine applies resource constraints and exception precedence', async () => {
        await engine.useLists([{ name: 'original-test-rules', raw: '/vendor/ad.js$script\n@@/vendor/ad.js?allowed=1$script' }]);
        assert.equal(engine.matchRequest(request('/vendor/ad.js')), 1);
        assert.equal(engine.matchRequest(request('/vendor/ad.js', 'image')), 0);
        assert.equal(engine.matchRequest(request('/vendor/ad.js?allowed=1')), 2);
        assert.equal(engine.matchRequest(request('/media/sample.mp4', 'media')), 0);
    });
    await t.test('same checked-in lists used by Brave block fixture ad while preserving media', async () => {
        const names = ['easylist', 'easyprivacy'];
        const lists = await Promise.all(names.map(async name => ({ name, raw: await readFile(new URL(`../filters/inputs/${name}.txt`, import.meta.url), 'utf8') })));
        await engine.useLists(lists);
        assert.equal(engine.matchRequest(request('/vendor/doubleclick.min.js')), 1);
        assert.equal(engine.matchRequest(request('/media/sample.mp4', 'media')), 0);
        assert.equal(engine.matchRequest(request('/media/master.m3u8', 'media')), 0);
        assert.equal(engine.matchRequest(request('/ordinary-player.js')), 0);
    });
});
