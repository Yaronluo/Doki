import pathlib
import shutil
import subprocess
import unittest


class TMDBRelayTests(unittest.TestCase):
    def run_node(self, script):
        node = shutil.which("node") or (
            "/opt/homebrew/bin/node" if pathlib.Path("/opt/homebrew/bin/node").exists() else None
        )
        if not node:
            self.skipTest("node binary not available")
        worker = pathlib.Path(__file__).resolve().parents[1] / "cloudflare/doki-relay-worker.js"
        result = subprocess.run(
            [node, "--input-type=module", "-", worker.as_uri()],
            capture_output=True,
            text=True,
            input=script,
        )
        if result.returncode:
            self.fail(result.stderr or result.stdout)

    def test_company_search_company_details_and_expanded_tmdb_routes(self):
        self.run_node(r"""
import assert from 'node:assert/strict';
const worker = (await import(process.argv[2])).default;
const env = {
    RELAY_KEY: 'fixture',
    TMDB_HOST: 'tmdb.example.invalid',
    TMDB_READ_ACCESS_TOKEN: 'server-token-fixture',
};
globalThis.caches = {
    default: {
        match: async () => undefined,
        put: async () => {},
    },
};
const calls = [];
globalThis.fetch = async (url, init) => {
    const headers = Object.fromEntries(init.headers.entries());
    calls.push({ url: String(url), method: init.method, headers });
    return new Response(JSON.stringify({ results: [{ id: 5438, name: 'Kyoto Animation', logo_path: '/leZ8.png' }] }), {
        status: 200,
        headers: { 'content-type': 'application/json' },
    });
};
const ctx = { waitUntil: () => {} };
const headers = { 'x-doki-relay-key': 'fixture' };

const search = await worker.fetch(new Request(
    'https://tmdb.example.invalid/3/search/company?query=Kyoto%20Animation&language=zh-CN',
    { method: 'GET', headers },
), env, ctx);
assert.equal(search.status, 200);
assert.equal(calls.length, 1);
assert.equal(calls[0].url, 'https://api.themoviedb.org/3/search/company?query=Kyoto%20Animation&language=zh-CN');
assert.equal(calls[0].headers.authorization, 'Bearer server-token-fixture');

const company = await worker.fetch(new Request(
    'https://tmdb.example.invalid/3/company/5438',
    { method: 'GET', headers },
), env, ctx);
assert.equal(company.status, 200);
assert.equal(calls[1].url, 'https://api.themoviedb.org/3/company/5438');

for (const path of [
    '/3/discover/tv?with_genres=16&language=zh-CN',
    '/3/discover/movie?with_genres=16&language=zh-CN',
    '/3/trending/tv/week?language=zh-CN',
    '/3/trending/movie/day',
    '/3/tv/123/recommendations?language=zh-CN',
    '/3/movie/123/recommendations?language=zh-CN',
]) {
    const resp = await worker.fetch(new Request('https://tmdb.example.invalid' + path, {
        method: 'GET', headers,
    }), env, ctx);
    assert.equal(resp.status, 200, path);
    assert.equal(calls[calls.length - 1].url, 'https://api.themoviedb.org' + path);
}

const forbidden = await worker.fetch(new Request(
    'https://tmdb.example.invalid/3/search/keyword?query=x',
    { method: 'GET', headers },
), env, ctx);
assert.equal(forbidden.status, 403);
assert.equal(calls.length, 8);
""")

    def test_bangumi_tiered_edge_ttls(self):
        self.run_node(r"""
import assert from 'node:assert/strict';
const worker = (await import(process.argv[2])).default;
const now = Math.floor(Date.now() / 1000);
globalThis.caches = {
    default: {
        match: async () => new Response(JSON.stringify({ cached: true }), {
            status: 200,
            headers: {
                'content-type': 'application/json',
                'x-doki-cached-at': String(now),
            },
        }),
        put: async () => {},
    },
};
let fetchCount = 0;
globalThis.fetch = async () => {
    fetchCount += 1;
    throw new Error('fresh cache must not hit origin');
};
const env = { BGM_ROOT_HOST: 'example.invalid' };
const ctx = { waitUntil: () => {} };

async function check(path, expectedMaxAge) {
    const resp = await worker.fetch(new Request('https://api.example.invalid' + path, { method: 'GET' }), env, ctx);
    assert.equal(resp.status, 200, path);
    assert.equal(resp.headers.get('x-doki-cache'), 'HIT', path);
    assert.equal(resp.headers.get('cache-control'), `public, max-age=${expectedMaxAge}`, path);
    await resp.text();
}

await check('/v0/subjects/123/characters', 86400);
await check('/v0/subjects/123/relations', 86400);
await check('/v0/persons/42', 86400);
await check('/v0/characters/42', 86400);
await check('/calendar', 3600);
await check('/v0/subjects/123', 3600);
await check('/p1/subjects/123/comments', 3600);
await check('/p1/subjects/123/recommendations', 3600);
await check('/p1/trending/subjects?type=2&limit=20', 1800);
await check('/v0/episodes?subject_id=123', 1800);
await check('/v0/other', 600);
assert.equal(fetchCount, 0);
""")

    def test_bangumi_stale_while_revalidate_returns_immediately_and_updates_cache(self):
        self.run_node(r"""
import assert from 'node:assert/strict';
const worker = (await import(process.argv[2])).default;
const now = Math.floor(Date.now() / 1000);
const staleBody = JSON.stringify({ old: true });
const freshBody = JSON.stringify({ fresh: true });
const cacheState = { body: staleBody, cachedAt: now - 4000, puts: [] };
let releaseFetch;
const fetchGate = new Promise((resolve) => { releaseFetch = resolve; });
let fetchCalls = 0;
globalThis.fetch = async (url, init) => {
    fetchCalls += 1;
    assert.equal(String(url), 'https://api.bgm.tv/calendar');
    await fetchGate;
    return new Response(freshBody, {
        status: 200,
        headers: { 'content-type': 'application/json; charset=utf-8' },
    });
};
globalThis.caches = {
    default: {
        match: async () => new Response(cacheState.body, {
            status: 200,
            headers: {
                'content-type': 'application/json',
                'x-doki-cached-at': String(cacheState.cachedAt),
            },
        }),
        put: async (req, resp) => {
            const text = await resp.clone().text();
            const headers = Object.fromEntries(resp.headers.entries());
            cacheState.body = text;
            cacheState.cachedAt = Number(headers['x-doki-cached-at'] || 0);
            cacheState.puts.push({ text, headers });
        },
    },
};
const env = { BGM_ROOT_HOST: 'example.invalid' };
const waits = [];
const ctx = { waitUntil: (promise) => waits.push(promise) };
const started = Date.now();
const resp = await worker.fetch(new Request('https://api.example.invalid/calendar', { method: 'GET' }), env, ctx);
assert.equal(resp.status, 200);
assert.equal(resp.headers.get('x-doki-cache'), 'STALE-REVALIDATING');
assert.equal(resp.headers.get('cache-control'), 'public, max-age=60');
assert.equal(await resp.text(), staleBody);
assert.ok(Date.now() - started < 300);
assert.equal(fetchCalls, 1);
assert.equal(waits.length, 1);
assert.equal(cacheState.puts.length, 0);

releaseFetch();
await Promise.all(waits);
assert.equal(cacheState.puts.length, 1);
assert.equal(cacheState.body, freshBody);
assert.ok(cacheState.cachedAt >= now);

// A subsequent request within the fresh window is a plain HIT.
const hit = await worker.fetch(new Request('https://api.example.invalid/calendar', { method: 'GET' }), env, ctx);
assert.equal(hit.headers.get('x-doki-cache'), 'HIT');
assert.equal(hit.headers.get('cache-control'), 'public, max-age=3600');
assert.equal(await hit.text(), freshBody);
""")

    def test_bangumi_no_cache_forces_foreground_fetch_and_serves_stale_on_502(self):
        self.run_node(r"""
import assert from 'node:assert/strict';
const worker = (await import(process.argv[2])).default;
const now = Math.floor(Date.now() / 1000);
const staleBody = JSON.stringify({ cached: true });
let fetchCalls = 0;
globalThis.fetch = async (url, init) => {
    fetchCalls += 1;
    assert.equal(String(url), 'https://api.bgm.tv/v0/subjects/123');
    return new Response('Bad Gateway', {
        status: 502,
        headers: { 'content-type': 'text/plain' },
    });
};
globalThis.caches = {
    default: {
        match: async () => new Response(staleBody, {
            status: 200,
            headers: {
                'content-type': 'application/json',
                'x-doki-cached-at': String(now),
            },
        }),
        put: async () => {},
    },
};
const env = { BGM_ROOT_HOST: 'example.invalid' };
const waits = [];
const ctx = { waitUntil: (promise) => waits.push(promise) };
const resp = await worker.fetch(new Request('https://api.example.invalid/v0/subjects/123', {
    method: 'GET',
    headers: { 'x-doki-no-cache': '1' },
}), env, ctx);
assert.equal(resp.status, 200);
assert.equal(resp.headers.get('x-doki-cache'), 'STALE');
assert.equal(resp.headers.get('x-doki-stale-reason'), 'upstream-502');
assert.equal(resp.headers.get('cache-control'), 'public, max-age=60');
assert.equal(await resp.text(), staleBody);
assert.equal(fetchCalls, 1);
assert.equal(waits.length, 0);
""")

    def test_bangumi_no_cache_returns_foreground_success_as_revalidated(self):
        self.run_node(r"""
import assert from 'node:assert/strict';
const worker = (await import(process.argv[2])).default;
const now = Math.floor(Date.now() / 1000);
const freshBody = JSON.stringify({ fresh: true });
let fetchCalls = 0;
globalThis.fetch = async () => {
    fetchCalls += 1;
    return new Response(freshBody, {
        status: 200,
        headers: { 'content-type': 'application/json' },
    });
};
globalThis.caches = {
    default: {
        match: async () => new Response(JSON.stringify({ cached: true }), {
            status: 200,
            headers: {
                'content-type': 'application/json',
                'x-doki-cached-at': String(now),
            },
        }),
        put: async () => {},
    },
};
const env = { BGM_ROOT_HOST: 'example.invalid' };
const waits = [];
const ctx = { waitUntil: (promise) => waits.push(promise) };
const resp = await worker.fetch(new Request('https://api.example.invalid/v0/episodes?subject_id=1', {
    method: 'GET',
    headers: { 'x-doki-no-cache': '1' },
}), env, ctx);
assert.equal(resp.status, 200);
assert.equal(resp.headers.get('x-doki-cache'), 'REVALIDATED');
assert.equal(resp.headers.get('cache-control'), 'public, max-age=1800');
assert.equal(await resp.text(), freshBody);
assert.equal(fetchCalls, 1);
await Promise.all(waits);
""")

    def test_bangumi_swr_background_failure_is_silent(self):
        self.run_node(r"""
import assert from 'node:assert/strict';
const worker = (await import(process.argv[2])).default;
const now = Math.floor(Date.now() / 1000);
const staleBody = JSON.stringify({ cached: true });
let putCount = 0;
globalThis.fetch = async () => {
    throw new Error('origin down');
};
globalThis.caches = {
    default: {
        match: async () => new Response(staleBody, {
            status: 200,
            headers: {
                'content-type': 'application/json',
                'x-doki-cached-at': String(now - 2000),
            },
        }),
        put: async () => { putCount += 1; },
    },
};
const env = { BGM_ROOT_HOST: 'example.invalid' };
const waits = [];
const ctx = { waitUntil: (promise) => waits.push(promise) };
const resp = await worker.fetch(new Request('https://api.example.invalid/p1/trending/subjects?type=2', { method: 'GET' }), env, ctx);
assert.equal(resp.headers.get('x-doki-cache'), 'STALE-REVALIDATING');
assert.equal(resp.headers.get('cache-control'), 'public, max-age=60');
assert.equal(await resp.text(), staleBody);
await Promise.all(waits);
assert.equal(putCount, 0);
""")

    def test_bangumi_expired_and_origin_failure_falls_back_to_stale(self):
        self.run_node(r"""
import assert from 'node:assert/strict';
const worker = (await import(process.argv[2])).default;
const now = Math.floor(Date.now() / 1000);
const staleBody = JSON.stringify({ cached: true });
globalThis.fetch = async () => new Response('<html>not json</html>', {
    status: 200,
    headers: { 'content-type': 'text/html' },
});
globalThis.caches = {
    default: {
        match: async () => new Response(staleBody, {
            status: 200,
            headers: {
                'content-type': 'application/json',
                'x-doki-cached-at': String(now - 10),
            },
        }),
        put: async () => {},
    },
};
const env = { BGM_ROOT_HOST: 'example.invalid' };
const waits = [];
const ctx = { waitUntil: (promise) => waits.push(promise) };
const resp = await worker.fetch(new Request('https://api.example.invalid/v0/subjects/123', {
    method: 'GET',
    headers: { 'x-doki-no-cache': '1' },
}), env, ctx);
assert.equal(resp.headers.get('x-doki-cache'), 'STALE');
assert.equal(resp.headers.get('x-doki-stale-reason'), 'upstream-non-json');
assert.equal(await resp.text(), staleBody);
""")

    def test_bangumi_swr_non_json_revalidation_does_not_replace_cache(self):
        self.run_node(r"""
import assert from 'node:assert/strict';
const worker = (await import(process.argv[2])).default;
const now = Math.floor(Date.now() / 1000);
const staleBody = JSON.stringify({ cached: true });
let putCount = 0;
globalThis.fetch = async () => new Response('not-json', {
    status: 200,
    headers: { 'content-type': 'application/json' },
});
globalThis.caches = {
    default: {
        match: async () => new Response(staleBody, {
            status: 200,
            headers: {
                'content-type': 'application/json',
                'x-doki-cached-at': String(now - 2000),
            },
        }),
        put: async () => { putCount += 1; },
    },
};
const env = { BGM_ROOT_HOST: 'example.invalid' };
const waits = [];
const ctx = { waitUntil: (promise) => waits.push(promise) };
const resp = await worker.fetch(new Request('https://api.example.invalid/p1/trending/subjects', { method: 'GET' }), env, ctx);
assert.equal(resp.headers.get('x-doki-cache'), 'STALE-REVALIDATING');
assert.equal(await resp.text(), staleBody);
await Promise.all(waits);
assert.equal(putCount, 0);
""")


    def test_bangumi_post_search_canonical_cache_and_stale_if_error(self):
        self.run_node(r"""
import assert from 'node:assert/strict';
const worker = (await import(process.argv[2])).default;
const store = new Map();
let fetchCalls = 0;
let failOrigin = false;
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
globalThis.fetch = async (url, init) => {
    fetchCalls += 1;
    assert.equal(init.method, 'POST');
    if (failOrigin) {
        return new Response('Bad Gateway', { status: 502, headers: { 'content-type': 'text/plain' } });
    }
    return new Response(JSON.stringify({ total: 1, data: [{ id: 400602, name: 'Frieren' }] }), {
        status: 200,
        headers: { 'content-type': 'application/json; charset=utf-8' },
    });
};
const env = { BGM_ROOT_HOST: 'example.invalid' };
const waits = [];
const ctx = { waitUntil: (p) => waits.push(p) };

// First POST populates cache
const r1 = await worker.fetch(new Request('https://api.example.invalid/v0/search/subjects?limit=24&offset=0', {
    method: 'POST',
    headers: { 'content-type': 'application/json' },
    body: JSON.stringify({ keyword: '芙莉莲', filter: { type: [2], nsfw: false } }),
}), env, ctx);
assert.equal(r1.status, 200);
assert.equal(r1.headers.get('x-doki-cache'), 'MISS');
assert.equal(r1.headers.get('cache-control'), 'public, max-age=1800');
await Promise.all(waits.splice(0));
assert.equal(fetchCalls, 1);

// Same logical JSON with reordered keys hits the exact same cache key
const r2 = await worker.fetch(new Request('https://api.example.invalid/v0/search/subjects?offset=0&limit=24', {
    method: 'POST',
    headers: { 'content-type': 'application/json' },
    body: JSON.stringify({ filter: { nsfw: false, type: [2] }, keyword: '芙莉莲' }),
}), env, ctx);
assert.equal(r2.status, 200);
assert.equal(r2.headers.get('x-doki-cache'), 'HIT');
assert.equal(fetchCalls, 1);

// Forced refresh when Bangumi returns 502 serves stale cached JSON
failOrigin = true;
const r3 = await worker.fetch(new Request('https://api.example.invalid/v0/search/subjects?limit=24&offset=0', {
    method: 'POST',
    headers: { 'content-type': 'application/json', 'x-doki-no-cache': '1' },
    body: JSON.stringify({ keyword: '芙莉莲', filter: { type: [2], nsfw: false } }),
}), env, ctx);
assert.equal(r3.status, 200);
assert.equal(r3.headers.get('x-doki-cache'), 'STALE');
assert.equal(r3.headers.get('x-doki-stale-reason'), 'upstream-502');
assert.equal(fetchCalls, 2);
""")

    def test_tmdb_credits_routes_allowed(self):
        self.run_node(r"""
import assert from 'node:assert/strict';
const worker = (await import(process.argv[2])).default;
const env = {
    RELAY_KEY: 'fixture',
    TMDB_HOST: 'tmdb.example.invalid',
    TMDB_READ_ACCESS_TOKEN: 'server-token-fixture',
};
globalThis.caches = { default: { match: async () => undefined, put: async () => {} } };
globalThis.fetch = async () => new Response(JSON.stringify({ cast: [], crew: [] }), {
    status: 200,
    headers: { 'content-type': 'application/json' },
});
const ctx = { waitUntil: () => {} };
const headers = { 'x-doki-relay-key': 'fixture' };
for (const path of ['/3/tv/123/aggregate_credits?language=zh-CN', '/3/tv/123/credits', '/3/movie/456/credits']) {
    const resp = await worker.fetch(new Request('https://tmdb.example.invalid' + path, { method: 'GET', headers }), env, ctx);
    assert.equal(resp.status, 200, path);
}
""")

    def test_bangumi_kv_l2_cache_hit_backfill_stale_and_post_persons(self):
        self.run_node(r"""
import assert from 'node:assert/strict';
const worker = (await import(process.argv[2])).default;
const edgeStore = new Map();
const kvStore = new Map();
let kvWrites = 0;
let fetchCalls = 0;
let originDown = false;

globalThis.caches = {
    default: {
        match: async (req) => {
            const entry = edgeStore.get(req.url);
            return entry ? entry.clone() : undefined;
        },
        put: async (req, resp) => {
            edgeStore.set(req.url, resp.clone());
        },
    },
};

const kv = {
    getWithMetadata: async (key) => {
        const entry = kvStore.get(key);
        return entry ? { value: entry.value, metadata: entry.metadata } : { value: null, metadata: null };
    },
    put: async (key, value, opts) => {
        kvWrites += 1;
        kvStore.set(key, { value, metadata: opts?.metadata || {} });
    },
};

globalThis.fetch = async (url, init) => {
    fetchCalls += 1;
    if (originDown) {
        return new Response('Bad Gateway', { status: 502, headers: { 'content-type': 'text/plain' } });
    }
    return new Response(JSON.stringify({ id: 48406, name: 'jeki' }), {
        status: 200,
        headers: { 'content-type': 'application/json; charset=utf-8' },
    });
};

const env = { BGM_ROOT_HOST: 'example.invalid', BGM_CACHE: kv };
const waits = [];
const ctx = { waitUntil: (p) => waits.push(p) };

// 1. Cold miss populates both L1 edge cache and L2 KV store
const r1 = await worker.fetch(new Request('https://api.example.invalid/v0/persons/48406', { method: 'GET' }), env, ctx);
assert.equal(r1.status, 200);
assert.equal(r1.headers.get('x-doki-cache'), 'MISS');
await Promise.all(waits.splice(0));
assert.equal(fetchCalls, 1);
assert.equal(kvWrites, 1);

// 2. Evict L1 edge cache (simulating a different Cloudflare POP or cold restart) -> L2 KV serves HIT-KV and backfills L1
edgeStore.clear();
const r2 = await worker.fetch(new Request('https://api.example.invalid/v0/persons/48406', { method: 'GET' }), env, ctx);
assert.equal(r2.status, 200);
assert.equal(r2.headers.get('x-doki-cache'), 'HIT-KV');
assert.equal(await r2.text(), JSON.stringify({ id: 48406, name: 'jeki' }));
await Promise.all(waits.splice(0));
assert.equal(fetchCalls, 1);
assert.equal(edgeStore.size, 1);

// 3. Evict L1 and force refresh while origin is down -> L2 KV serves STALE without 502
edgeStore.clear();
originDown = true;
const r3 = await worker.fetch(new Request('https://api.example.invalid/v0/persons/48406', {
    method: 'GET',
    headers: { 'x-doki-no-cache': '1' },
}), env, ctx);
assert.equal(r3.status, 200);
assert.equal(r3.headers.get('x-doki-cache'), 'STALE');
assert.equal(r3.headers.get('x-doki-stale-reason'), 'upstream-502');
assert.equal(await r3.text(), JSON.stringify({ id: 48406, name: 'jeki' }));

// 4. POST /v0/search/persons is also cached canonically
originDown = false;
const p1 = await worker.fetch(new Request('https://api.example.invalid/v0/search/persons', {
    method: 'POST',
    headers: { 'content-type': 'application/json' },
    body: JSON.stringify({ keyword: 'JR东日本企画', filter: { career: ['producer'] } }),
}), env, ctx);
assert.equal(p1.status, 200);
assert.equal(p1.headers.get('x-doki-cache'), 'MISS');
await Promise.all(waits.splice(0));
const p2 = await worker.fetch(new Request('https://api.example.invalid/v0/search/persons', {
    method: 'POST',
    headers: { 'content-type': 'application/json' },
    body: JSON.stringify({ filter: { career: ['producer'] }, keyword: 'JR东日本企画' }),
}), env, ctx);
assert.equal(p2.status, 200);
assert.equal(p2.headers.get('x-doki-cache'), 'HIT');

// 5. POST /v0/search/characters is also cached canonically
const c1 = await worker.fetch(new Request('https://api.example.invalid/v0/search/characters', {
    method: 'POST',
    headers: { 'content-type': 'application/json' },
    body: JSON.stringify({ keyword: '芙莉莲', filter: { nsfw: false } }),
}), env, ctx);
assert.equal(c1.status, 200);
assert.equal(c1.headers.get('x-doki-cache'), 'MISS');
await Promise.all(waits.splice(0));
const c2 = await worker.fetch(new Request('https://api.example.invalid/v0/search/characters', {
    method: 'POST',
    headers: { 'content-type': 'application/json' },
    body: JSON.stringify({ filter: { nsfw: false }, keyword: '芙莉莲' }),
}), env, ctx);
assert.equal(c2.status, 200);
assert.equal(c2.headers.get('x-doki-cache'), 'HIT');

// 6. Empty search POST responses are NOT cached (BYPASS-EMPTY) so transient misses never stick
const prevFetch = globalThis.fetch;
let emptyQueryHits = 0;
globalThis.fetch = async (url, init) => {
    emptyQueryHits += 1;
    if (emptyQueryHits === 1) {
        return new Response(JSON.stringify({ total: 0, data: [] }), {
            status: 200,
            headers: { 'content-type': 'application/json; charset=utf-8' },
        });
    }
    return new Response(JSON.stringify({ total: 1, data: [{ id: 17491, name: '高橋李依' }] }), {
        status: 200,
        headers: { 'content-type': 'application/json; charset=utf-8' },
    });
};
const e1 = await worker.fetch(new Request('https://api.example.invalid/v0/search/persons', {
    method: 'POST',
    headers: { 'content-type': 'application/json' },
    body: JSON.stringify({ keyword: '高橋李依', filter: { career: ['seiyu'] } }),
}), env, ctx);
assert.equal(e1.status, 200);
assert.equal(e1.headers.get('x-doki-cache'), 'BYPASS-EMPTY');
await Promise.all(waits.splice(0));
const e2 = await worker.fetch(new Request('https://api.example.invalid/v0/search/persons', {
    method: 'POST',
    headers: { 'content-type': 'application/json' },
    body: JSON.stringify({ keyword: '高橋李依', filter: { career: ['seiyu'] } }),
}), env, ctx);
assert.equal(e2.status, 200);
assert.equal(e2.headers.get('x-doki-cache'), 'MISS');
assert.equal(JSON.parse(await e2.text()).data.length, 1);
globalThis.fetch = prevFetch;
""")

    def test_bangumi_archive_origin_routes_public_falls_back_on_error_and_never_sees_auth(self):
        self.run_node(r"""
import assert from 'node:assert/strict';
const worker = (await import(process.argv[2])).default;
const calls = [];
let archiveDown = false;

globalThis.caches = {
    default: {
        match: async () => undefined,
        put: async () => {},
    },
};

globalThis.fetch = async (url, init) => {
    const u = String(url);
    const hdrs = new Headers(init?.headers || {});
    calls.push({ url: u, key: hdrs.get('x-doki-origin-key'), auth: hdrs.get('authorization') });
    if (u.startsWith('https://archive.example.invalid/bgm-origin')) {
        if (archiveDown) {
            return new Response('Bad Gateway', { status: 502 });
        }
        return new Response(JSON.stringify({ id: 48406, source: 'vps' }), {
            status: 200,
            headers: {
                'content-type': 'application/json; charset=utf-8',
                'x-doki-origin-source': 'archive',
            },
        });
    }
    return new Response(JSON.stringify({ id: 48406, source: 'official' }), {
        status: 200,
        headers: { 'content-type': 'application/json; charset=utf-8' },
    });
};

const env = {
    BGM_ROOT_HOST: 'example.invalid',
    BGM_ARCHIVE_ORIGIN: 'https://archive.example.invalid/bgm-origin',
    BGM_ARCHIVE_ORIGIN_KEY: 'top-secret-origin-key',
};
const waits = [];
const ctx = { waitUntil: (p) => waits.push(p) };

// 1. Public API routes to archive origin with secret header
const r1 = await worker.fetch(new Request('https://api.example.invalid/v0/persons/48406/subjects', { method: 'GET' }), env, ctx);
assert.equal(r1.status, 200);
assert.equal(r1.headers.get('x-doki-origin-source'), 'archive');
assert.equal((await r1.json()).source, 'vps');
assert.equal(calls[0].url, 'https://archive.example.invalid/bgm-origin/v0/persons/48406/subjects');
assert.equal(calls[0].key, 'top-secret-origin-key');

// 2. next.bgm.tv public route gets /next prefix on archive origin
const r2 = await worker.fetch(new Request('https://next.example.invalid/p1/trending/subjects?type=2', { method: 'GET' }), env, ctx);
assert.equal(r2.status, 200);
assert.equal(calls[1].url, 'https://archive.example.invalid/bgm-origin/next/p1/trending/subjects?type=2');

// 3. Archive origin 502 transparently falls back to official api.bgm.tv without leaking origin key
archiveDown = true;
const r3 = await worker.fetch(new Request('https://api.example.invalid/v0/subjects/8', { method: 'GET' }), env, ctx);
assert.equal(r3.status, 200);
assert.equal((await r3.json()).source, 'official');
assert.equal(calls[2].url, 'https://archive.example.invalid/bgm-origin/v0/subjects/8');
assert.equal(calls[3].url, 'https://api.bgm.tv/v0/subjects/8');
assert.equal(calls[3].key, null);

// 4. Authenticated /v0/me bypasses archive origin completely and preserves Authorization only to official
archiveDown = false;
const r4 = await worker.fetch(new Request('https://api.example.invalid/v0/me', {
    method: 'GET',
    headers: { authorization: 'Bearer user-token' },
}), env, ctx);
assert.equal(r4.status, 200);
assert.equal(calls[4].url, 'https://api.bgm.tv/v0/me');
assert.equal(calls[4].auth, 'Bearer user-token');
assert.equal(calls[4].key, null);

// 5. Archive origin skips KV reads and writes completely even if BGM_CACHE is still bound,
//    and partial-images responses cap cache-control to 30s
let kvReads = 0;
let kvWrites = 0;
const envWithKV = {
    ...env,
    BGM_CACHE: {
        getWithMetadata: async () => { kvReads += 1; return { value: null, metadata: null }; },
        put: async () => { kvWrites += 1; },
    },
};
globalThis.fetch = async () => new Response(JSON.stringify([{ id: 1, images: { large: 'https://lain.bgm.tv/pic/crt/l/x.jpg' } }]), {
    status: 200,
    headers: {
        'content-type': 'application/json; charset=utf-8',
        'x-doki-origin-source': 'archive',
    },
});
const r5Full = await worker.fetch(new Request('https://api.example.invalid/v0/subjects/11577', { method: 'GET' }), envWithKV, ctx);
assert.equal(r5Full.status, 200);
await Promise.all(waits.splice(0));
assert.equal(kvReads, 0);
assert.equal(kvWrites, 0);

globalThis.fetch = async () => new Response(JSON.stringify([{ id: 1, images: null }]), {
    status: 200,
    headers: {
        'content-type': 'application/json; charset=utf-8',
        'x-doki-origin-source': 'archive',
        'x-doki-partial-images': '1',
    },
});
const r5 = await worker.fetch(new Request('https://api.example.invalid/v0/subjects/11577/characters', { method: 'GET' }), envWithKV, ctx);
assert.equal(r5.status, 200);
assert.equal(r5.headers.get('cache-control'), 'public, max-age=30');
await Promise.all(waits.splice(0));
assert.equal(kvReads, 0);
assert.equal(kvWrites, 0);
""")

    def test_bangumi_kv_write_throttle_survives_l1_stale_revalidation(self):
        self.run_node(r"""
import assert from 'node:assert/strict';
const worker = (await import(process.argv[2])).default;
const edgeStore = new Map();
const kvStore = new Map();
let kvWrites = 0;
let fetchCalls = 0;

globalThis.caches = {
    default: {
        match: async (req) => {
            const entry = edgeStore.get(req.url);
            return entry ? entry.clone() : undefined;
        },
        put: async (req, resp) => {
            edgeStore.set(req.url, resp.clone());
        },
    },
};

const kv = {
    getWithMetadata: async (key) => {
        const entry = kvStore.get(key);
        return entry ? { value: entry.value, metadata: entry.metadata } : { value: null, metadata: null };
    },
    put: async (key, value, opts) => {
        kvWrites += 1;
        kvStore.set(key, { value, metadata: opts?.metadata || {} });
    },
};

const payload = JSON.stringify({ id: 400602, name: 'Frieren' });
globalThis.fetch = async () => {
    fetchCalls += 1;
    return new Response(payload, {
        status: 200,
        headers: { 'content-type': 'application/json; charset=utf-8' },
    });
};

const env = { BGM_ROOT_HOST: 'example.invalid', BGM_CACHE: kv };
const waits = [];
const ctx = { waitUntil: (p) => waits.push(p) };

// 1. Cold miss writes L1 + KV once
const r1 = await worker.fetch(new Request('https://api.example.invalid/v0/subjects/400602', { method: 'GET' }), env, ctx);
assert.equal(r1.status, 200);
await Promise.all(waits.splice(0));
assert.equal(kvWrites, 1);

// 2. Age only L1 cachedAt past freshTTL (3600s) while keeping kvWrittenAt recent -> STALE-REVALIDATING must NOT rewrite identical KV
for (const [k, resp] of edgeStore.entries()) {
    const hdrs = new Headers(resp.headers);
    const oldCachedAt = Number(hdrs.get('x-doki-cached-at')) - 4000;
    hdrs.set('x-doki-cached-at', String(oldCachedAt));
    edgeStore.set(k, new Response(await resp.clone().text(), { status: 200, headers: hdrs }));
}
const r2 = await worker.fetch(new Request('https://api.example.invalid/v0/subjects/400602', { method: 'GET' }), env, ctx);
assert.equal(r2.headers.get('x-doki-cache'), 'STALE-REVALIDATING');
await Promise.all(waits.splice(0));
assert.equal(fetchCalls, 2);
assert.equal(kvWrites, 1);

// 3. Forced no-cache refresh with unchanged body also respects KV write throttle
const r3 = await worker.fetch(new Request('https://api.example.invalid/v0/subjects/400602', {
    method: 'GET',
    headers: { 'x-doki-no-cache': '1' },
}), env, ctx);
assert.equal(r3.headers.get('x-doki-cache'), 'REVALIDATED');
await Promise.all(waits.splice(0));
assert.equal(fetchCalls, 3);
assert.equal(kvWrites, 1);
""")


if __name__ == "__main__":
    unittest.main()
