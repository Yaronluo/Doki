import pathlib
import shutil
import subprocess
import unittest


class DanmakuRelayTests(unittest.TestCase):
    def test_danmaku_relay_rejects_post_writes_and_allows_get_comments(self):
        node = shutil.which("node") or ("/opt/homebrew/bin/node" if pathlib.Path("/opt/homebrew/bin/node").exists() else None)
        if not node:
            self.skipTest("node binary not available")
        worker = pathlib.Path(__file__).resolve().parents[1] / "cloudflare/doki-relay-worker.js"
        subprocess.run([node, "--input-type=module", "-", worker.as_uri()], input=r"""
import assert from 'node:assert/strict';
const worker = (await import(process.argv[2])).default;
const env = {
    DANDAN_HOST: 'relay.example.invalid', RELAY_KEY: 'fixture',
    DANDANPLAY_APP_ID: 'fixture', DANDANPLAY_APP_SECRET: 'fixture',
};
globalThis.caches = { default: { match: async () => undefined, put: async () => undefined } };
const fetched = [];
globalThis.fetch = async (url, init) => {
    fetched.push({ url: String(url), method: init.method });
    return new Response(JSON.stringify({ count: 0, comments: [] }), {
        status: 200,
        headers: { 'content-type': 'application/json' },
    });
};
const pending = [];
const ctx = { waitUntil: (p) => { pending.push(p); } };
const flushPending = async () => {
    while (pending.length > 0) await pending.shift();
};
const post = path => worker.fetch(new Request('https://relay.example.invalid' + path, {
    method: 'POST', headers: { 'x-doki-relay-key': 'fixture' }, body: '{}',
}), env, ctx);
assert.equal((await post('/api/v2/comment/123456')).status, 405);
assert.equal((await post('/api/v2/comment/123456/app')).status, 405);
assert.equal(fetched.length, 0);

const getResp = await worker.fetch(new Request('https://relay.example.invalid/api/v2/comment/123456', {
    method: 'GET', headers: { 'x-doki-relay-key': 'fixture' },
}), env, ctx);
assert.equal(getResp.status, 200);
assert.deepEqual(fetched, [{ url: 'https://api.dandanplay.net/api/v2/comment/123456', method: 'GET' }]);
""", text=True, check=True)

    def test_bangumi_relay_allows_token_create_csrf_page_and_preserves_cookies(self):
        node = shutil.which("node") or ("/opt/homebrew/bin/node" if pathlib.Path("/opt/homebrew/bin/node").exists() else None)
        if not node:
            self.skipTest("node binary not available")
        worker = pathlib.Path(__file__).resolve().parents[1] / "cloudflare/doki-relay-worker.js"
        subprocess.run([node, "--input-type=module", "-", worker.as_uri()], input=r"""
import assert from 'node:assert/strict';
const worker = (await import(process.argv[2])).default;
const env = { BGM_ROOT_HOST: 'bgm.example.invalid' };
let cachePuts = 0;
globalThis.caches = {
    default: {
        match: async () => undefined,
        put: async () => { cachePuts += 1; },
    },
};
const calls = [];
globalThis.fetch = async (url, init) => {
    const hdrs = Object.fromEntries(init.headers.entries());
    calls.push({ url: String(url), method: init.method, headers: hdrs });
    if (String(url).endsWith('/demo/access-token/create')) {
        return new Response('<input type="hidden" name="csrf_token" value="1:tok">', {
            status: 200,
            headers: {
                'content-type': 'text/html; charset=utf-8',
                'set-cookie': 'csrf-secret=1%3Atok; Path=/; HttpOnly; Secure',
            },
        });
    }
    return new Response('"synthetic_token_123456789"', {
        status: 200,
        headers: { 'content-type': 'application/json; charset=utf-8' },
    });
};
const pending = [];
const ctx = { waitUntil: (p) => { pending.push(p); } };
const flushPending = async () => {
    while (pending.length > 0) await pending.shift();
};

const createResp = await worker.fetch(new Request('https://next.bgm.example.invalid/demo/access-token/create', {
    method: 'GET',
    headers: { cookie: 'chii_auth=synthetic' },
}), env, ctx);
assert.equal(createResp.status, 200);
assert.equal(createResp.headers.get('x-doki-cache'), 'BYPASS');
assert.equal(createResp.headers.get('cache-control'), 'no-store');
assert.equal(createResp.headers.get('set-cookie'), 'csrf-secret=1%3Atok; Path=/; HttpOnly; Secure');
assert.equal(cachePuts, 0);
assert.equal(calls[0].url, 'https://next.bgm.tv/demo/access-token/create');
assert.equal(calls[0].headers.cookie, 'chii_auth=synthetic');

const postResp = await worker.fetch(new Request('https://next.bgm.example.invalid/demo/access-tokens', {
    method: 'POST',
    headers: {
        cookie: 'chii_auth=synthetic; csrf-secret=1%3Atok',
        origin: 'https://next.bgm.tv',
        referer: 'https://next.bgm.tv/demo/access-token/create',
        'sec-fetch-site': 'same-origin',
        'content-type': 'application/json',
    },
    body: JSON.stringify({ name: 'Doki iPhone', days: 365, csrf_token: '1:tok' }),
}), env, ctx);
assert.equal(postResp.status, 200);
assert.equal(calls[1].url, 'https://next.bgm.tv/demo/access-tokens');
assert.equal(calls[1].headers['sec-fetch-site'], 'same-origin');
assert.equal(calls[1].headers.origin, 'https://next.bgm.tv');
assert.equal(calls[1].headers.referer, 'https://next.bgm.tv/demo/access-token/create');
assert.equal(calls[1].headers.cookie, 'chii_auth=synthetic; csrf-secret=1%3Atok');

const blocked = await worker.fetch(new Request('https://next.bgm.example.invalid/demo/other', {
    method: 'GET',
}), env, ctx);
assert.equal(blocked.status, 403);
""", text=True, check=True)

    def test_bangumi_relay_serves_stale_snapshot_on_upstream_failure(self):
        node = shutil.which("node") or ("/opt/homebrew/bin/node" if pathlib.Path("/opt/homebrew/bin/node").exists() else None)
        if not node:
            self.skipTest("node binary not available")
        worker = pathlib.Path(__file__).resolve().parents[1] / "cloudflare/doki-relay-worker.js"
        subprocess.run([node, "--input-type=module", "-", worker.as_uri()], input=r"""
import assert from 'node:assert/strict';
const worker = (await import(process.argv[2])).default;
const env = { BGM_ROOT_HOST: 'bgm.example.invalid' };
const store = new Map();
globalThis.caches = {
    default: {
        match: async (req) => {
            const entry = store.get(req.url);
            return entry ? entry.clone() : undefined;
        },
        put: async (req, resp) => {
            store.set(req.url, resp.clone());
        },
    },
};
const pending = [];
const ctx = { waitUntil: (p) => { pending.push(p); } };
const flushPending = async () => {
    while (pending.length > 0) await pending.shift();
};

let mode = 'ok-v1';
let upstreamCalls = 0;
globalThis.fetch = async (url, init) => {
    upstreamCalls += 1;
    if (mode === 'ok-v1') {
        return new Response(JSON.stringify({ id: 42, name: 'v1' }), {
            status: 200,
            headers: { 'content-type': 'application/json' },
        });
    }
    if (mode === 'ok-v2') {
        return new Response(JSON.stringify({ id: 42, name: 'v2' }), {
            status: 200,
            headers: { 'content-type': 'application/json' },
        });
    }
    if (mode === '502') {
        return new Response('Bad Gateway', { status: 502, headers: { 'content-type': 'text/plain' } });
    }
    if (mode === 'html-200') {
        return new Response('<html>maintenance</html>', { status: 200, headers: { 'content-type': 'text/html' } });
    }
    if (mode === '404') {
        return new Response(JSON.stringify({ title: 'Not Found' }), { status: 404, headers: { 'content-type': 'application/json' } });
    }
    throw new Error('network down');
};

const req = (extraHeaders = {}) => new Request('https://api.bgm.example.invalid/v0/subjects/42', {
    method: 'GET',
    headers: extraHeaders,
});

// 1. Cold miss populates 7-day stale cache.
const r1 = await worker.fetch(req(), env, ctx);
await flushPending();
assert.equal(r1.status, 200);
assert.equal(r1.headers.get('x-doki-cache'), 'MISS');
assert.equal(r1.headers.get('cache-control'), 'public, max-age=3600');
assert.deepEqual(await r1.json(), { id: 42, name: 'v1' });
assert.equal(upstreamCalls, 1);

const cacheKey = 'https://api.bgm.tv/v0/subjects/42?__doki_cv=3';
const stored = store.get(cacheKey);
assert.ok(stored);
assert.equal(stored.headers.get('cache-control'), 'public, max-age=604800');

// 2. Fresh HIT skips upstream.
const r2 = await worker.fetch(req(), env, ctx);
assert.equal(r2.headers.get('x-doki-cache'), 'HIT');
assert.equal(upstreamCalls, 1);

// Age the cached object past the 1h subject-detail fresh window.
const staleHeaders = new Headers(stored.headers);
staleHeaders.set('x-doki-cached-at', String(Math.floor(Date.now() / 1000) - 4000));
store.set(cacheKey, new Response(await stored.clone().text(), {
    status: 200,
    headers: staleHeaders,
}));

const bypass = { 'x-doki-no-cache': '1' };

// 3. Upstream 502 -> STALE cached JSON on foreground bypass fetch.
mode = '502';
const r3 = await worker.fetch(req(bypass), env, ctx);
assert.equal(r3.status, 200);
assert.equal(r3.headers.get('x-doki-cache'), 'STALE');
assert.equal(r3.headers.get('x-doki-stale-reason'), 'upstream-502');
assert.deepEqual(await r3.json(), { id: 42, name: 'v1' });

// 4. Upstream network throw -> STALE cached JSON on foreground bypass fetch.
mode = 'throw';
const r4 = await worker.fetch(req(bypass), env, ctx);
assert.equal(r4.status, 200);
assert.equal(r4.headers.get('x-doki-cache'), 'STALE');
assert.equal(r4.headers.get('x-doki-stale-reason'), 'upstream-error');
assert.deepEqual(await r4.json(), { id: 42, name: 'v1' });

// 5. Upstream 200 HTML maintenance page -> STALE cached JSON.
mode = 'html-200';
const r5 = await worker.fetch(req(bypass), env, ctx);
assert.equal(r5.status, 200);
assert.equal(r5.headers.get('x-doki-cache'), 'STALE');
assert.equal(r5.headers.get('x-doki-stale-reason'), 'upstream-non-json');
assert.deepEqual(await r5.json(), { id: 42, name: 'v1' });

// 6. Upstream 404 is never masked with stale data.
mode = '404';
const r6 = await worker.fetch(req(bypass), env, ctx);
assert.equal(r6.status, 404);
assert.equal(r6.headers.get('x-doki-cache'), 'BYPASS');

// 7. Upstream recovery revalidates and refreshes cache.
mode = 'ok-v2';
const r7 = await worker.fetch(req(bypass), env, ctx);
assert.equal(r7.status, 200);
assert.equal(r7.headers.get('x-doki-cache'), 'REVALIDATED');
assert.deepEqual(await r7.json(), { id: 42, name: 'v2' });

// 8. Authenticated requests never use or leak public stale cache.
mode = 'throw';
const r8 = await worker.fetch(req({ authorization: 'Bearer secret' }), env, ctx);
assert.equal(r8.status, 502);
assert.equal(r8.headers.get('x-doki-cache'), 'ERROR');
""", text=True, check=True)


    def test_skip_community_relay_routes_and_cache(self) -> None:
        node = shutil.which("node") or ("/opt/homebrew/bin/node" if pathlib.Path("/opt/homebrew/bin/node").exists() else None)
        if not node:
            self.skipTest("node binary not available")
        worker = pathlib.Path(__file__).resolve().parents[1] / "cloudflare/doki-relay-worker.js"
        subprocess.run([node, "--input-type=module", "-", worker.as_uri()], input=r"""
import assert from 'node:assert/strict';
const worker = (await import(process.argv[2])).default;

const store = new Map();
globalThis.caches = {
  default: {
    async match(req) {
      const hit = store.get(typeof req === 'string' ? req : req.url);
      return hit ? hit.clone() : undefined;
    },
    async put(req, resp) {
      store.set(typeof req === 'string' ? req : req.url, resp.clone());
    },
  },
};

const calls = [];
globalThis.fetch = async (url) => {
  calls.push(String(url));
  return new Response(JSON.stringify({ ok: true, url: String(url) }), {
    status: 200,
    headers: { 'content-type': 'application/json; charset=utf-8' },
  });
};

const env = { TMDB_HOST: 'tmdb.relay.example', RELAY_KEY: 'personal-key' };
const ctx = { waitUntil(p) { return p; } };
const headers = { 'x-doki-relay-key': 'personal-key' };

// 1. TheIntroDB MISS -> HIT
const r1 = await worker.fetch(new Request('https://tmdb.relay.example/skip/theintrodb/v4/media?tmdb_id=209867&season=1&episode=2', { headers }), env, ctx);
assert.equal(r1.status, 200);
assert.equal(r1.headers.get('x-doki-cache'), 'MISS');
assert.equal(calls.at(-1), 'https://api.theintrodb.org/v4/media?tmdb_id=209867&season=1&episode=2');

const r2 = await worker.fetch(new Request('https://tmdb.relay.example/skip/theintrodb/v4/media?episode=2&season=1&tmdb_id=209867', { headers }), env, ctx);
assert.equal(r2.headers.get('x-doki-cache'), 'HIT');
assert.equal(calls.length, 1);

// 2. ARM v2 TMDB->MAL route
const r3 = await worker.fetch(new Request('https://tmdb.relay.example/skip/arm/v2/themoviedb?id=209867', { headers }), env, ctx);
assert.equal(r3.status, 200);
assert.equal(calls.at(-1), 'https://arm.haglund.dev/api/v2/themoviedb?id=209867');

// 3. AniSkip v2 route
const r4 = await worker.fetch(new Request('https://tmdb.relay.example/skip/aniskip/v2/skip-times/52991/2?types[]=op&episodeLength=0', { headers }), env, ctx);
assert.equal(r4.status, 200);
assert.equal(calls.at(-1), 'https://api.aniskip.com/v2/skip-times/52991/2?types[]=op&episodeLength=0');

// 4. Disallowed skip path returns 403 and POST returns 405
const r5 = await worker.fetch(new Request('https://tmdb.relay.example/skip/other/path', { headers }), env, ctx);
assert.equal(r5.status, 403);
const r6 = await worker.fetch(new Request('https://tmdb.relay.example/skip/theintrodb/v4/media?tmdb_id=1', { method: 'POST', headers }), env, ctx);
assert.equal(r6.status, 405);

// 5. robots.txt disallows crawlers on all relay hosts and bgm site proxy only permits login/OAuth paths
const bgmEnv = { BGM_ROOT_HOST: 'bgm.relay.example' };
const robots = await worker.fetch(new Request('https://bgm.relay.example/robots.txt'), bgmEnv, ctx);
assert.equal(robots.status, 200);
assert.match(await robots.text(), /Disallow: \//);
const blockedSite = await worker.fetch(new Request('https://bgm.relay.example/subject/400602'), bgmEnv, ctx);
assert.equal(blockedSite.status, 403);
const allowedLogin = await worker.fetch(new Request('https://bgm.relay.example/login'), bgmEnv, ctx);
assert.equal(allowedLogin.status, 200);
""", text=True, check=True)
