const TMDB_API_RE = /^\/3\/(configuration|tv\/\d+|tv\/\d+\/season\/\d+|tv\/\d+\/images|tv\/\d+\/season\/\d+\/images|tv\/\d+\/recommendations|tv\/\d+\/aggregate_credits|tv\/\d+\/credits|movie\/\d+|movie\/\d+\/images|movie\/\d+\/recommendations|movie\/\d+\/credits|company\/\d+|search\/(tv|movie|company)|discover\/(tv|movie)|trending\/(tv|movie)\/(day|week))$/;
const TMDB_IMG_RE = /^\/t\/p\/(original|w[0-9]+|h[0-9]+)\/[A-Za-z0-9_-]+\.(jpg|png|webp)$/;

const DANDAN_MATCH_RE = /^\/api\/v2\/(bangumi\/bgmtv\/\d+|bangumi\/season\/anime\/\d{4}\/\d{1,2}|bangumi\/\d+)$/;
const DANDAN_SEARCH_RE = /^\/api\/v2\/search\/episodes$/;
const DANDAN_COMMENT_RE = /^\/api\/v2\/comment\/\d+$/;

const BGM_API_RE = /^\/(v0|p1|calendar|search|subject|ep|me|oauth)(\/|$)/;
const BGM_LOGIN_TOKEN_RE = /^\/demo\/(access-tokens|access-token\/create)$/;
const BGM_SITE_RE = /^\/(login|FollowTheRabbit|signup\/captcha|oauth\/.+)$/;
const BGM_IMG_RE = /^\/(pic|r)\//;

const SKIP_THEINTRODB_RE = /^\/skip\/theintrodb\/v4\/media$/;
const SKIP_ARM_RE = /^\/skip\/arm\/v2\/themoviedb$/;
const SKIP_ANISKIP_RE = /^\/skip\/aniskip\/v2\/skip-times\/\d+\/\d+$/;
const SKIP_UPSTREAM_TIMEOUT_MS = 4_500;

const BGM_API_FRESH_SECONDS = 300;
const BGM_API_STALE_SECONDS = 604_800; // 7 days L1 stale-if-error retention
const BGM_KV_TTL_SECONDS = 2_592_000; // 30 days durable L2 KV retention across POPs
const BGM_KV_MAX_BYTES = 524_288; // 512 KB cap per KV entry
const BGM_UPSTREAM_TIMEOUT_MS = 12_000; // Foreground cold-miss budget (avoids 6s 502 on slow Bangumi search)
const BGM_BACKGROUND_TIMEOUT_MS = 8_000; // Non-blocking SWR background refresh budget
const BGM_ARCHIVE_TIMEOUT_MS = 6_000; // Fast budget for self-hosted Tokyo VPS archive origin before falling back to official
const BGM_PRIVATE_PATH_RE = /^\/(v0\/me|v0\/users\/|login|oauth\/|demo\/)/;

function bgmFreshSeconds(pathname) {
  if (pathname === "/p1/trending" || pathname.startsWith("/p1/trending/")) return 1800;
  if (
    pathname === "/v0/search/subjects" ||
    pathname === "/v0/search/persons" ||
    pathname === "/v0/search/characters"
  ) {
    return 1800;
  }
  if (pathname === "/calendar" || pathname.startsWith("/calendar/")) return 3600;
  if (/^\/v0\/subjects\/\d+\/(characters|persons|relations)$/.test(pathname)) return 86400;
  if (pathname.startsWith("/v0/persons/") || pathname.startsWith("/v0/characters/")) return 86400;
  if (/^\/v0\/subjects\/\d+\/?$/.test(pathname)) return 3600;
  if (pathname === "/v0/episodes" || pathname.startsWith("/v0/episodes/")) return 1800;
  if (/^\/p1\/subjects\/\d+\/(comments|recommendations)$/.test(pathname)) return 3600;
  return 600;
}

function bgmKVRefreshSeconds(pathname) {
  if (/^\/v0\/subjects\/\d+\/(characters|persons|relations)$/.test(pathname)) return 604_800;
  if (pathname.startsWith("/v0/persons/") || pathname.startsWith("/v0/characters/")) return 604_800;
  if (/^\/v0\/subjects\/\d+\/?$/.test(pathname)) return 86_400;
  if (/^\/p1\/subjects\/\d+\/(comments|recommendations)$/.test(pathname)) return 86_400;
  return 21_600; // 6h write throttle for dynamic calendar/trending/search/episodes
}

async function readBangumiKV(env, kvKey) {
  const store = env && env.BGM_CACHE;
  if (!store || typeof store.getWithMetadata !== "function") return null;
  try {
    const result = await store.getWithMetadata(kvKey, { type: "text" });
    if (!result || typeof result.value !== "string" || result.value.length === 0) return null;
    const meta = result.metadata && typeof result.metadata === "object" ? result.metadata : {};
    return {
      text: result.value,
      cachedAt: Number(meta.cachedAt || 0),
      contentType: typeof meta.contentType === "string" && meta.contentType
        ? meta.contentType
        : "application/json; charset=utf-8",
      hash: typeof meta.hash === "string" ? meta.hash : "",
    };
  } catch {
    return null;
  }
}

async function writeBangumiKV(env, kvKey, text, contentType, cachedAt, existingMeta, pathname, precomputedHash = "") {
  const store = env && env.BGM_CACHE;
  if (!store || typeof store.put !== "function") return false;
  if (!text || text.length > BGM_KV_MAX_BYTES) return false;
  try {
    const hash = precomputedHash || (await sha256Hex(text)).slice(0, 16);
    const minInterval = bgmKVRefreshSeconds(pathname);
    if (
      existingMeta &&
      existingMeta.hash === hash &&
      existingMeta.cachedAt > 0 &&
      cachedAt - existingMeta.cachedAt < minInterval
    ) {
      return false;
    }
    await store.put(kvKey, text, {
      expirationTtl: BGM_KV_TTL_SECONDS,
      metadata: { cachedAt, contentType, hash },
    });
    return true;
  } catch {
    // KV quota or transient errors must never break response delivery.
    return false;
  }
}

function extractKVMetaFromCached(cached, kvEntry) {
  if (kvEntry) return kvEntry;
  if (!cached) return null;
  const hash = cached.headers.get("x-doki-body-hash") || "";
  const writtenAt = Number(cached.headers.get("x-doki-kv-written-at") || "0");
  if (!hash || !writtenAt) return null;
  return { hash, cachedAt: writtenAt };
}

const BGM_POST_CACHE_MAX_BYTES = 16_384;

function canonicalizeJSON(value) {
  if (Array.isArray(value)) {
    return value.map(canonicalizeJSON);
  }
  if (value && typeof value === "object") {
    const sorted = {};
    for (const key of Object.keys(value).sort()) {
      sorted[key] = canonicalizeJSON(value[key]);
    }
    return sorted;
  }
  return value;
}

async function sha256Hex(text) {
  const bytes = new TextEncoder().encode(text);
  const digest = await crypto.subtle.digest("SHA-256", bytes);
  return [...new Uint8Array(digest)].map((b) => b.toString(16).padStart(2, "0")).join("");
}

async function fetchWithTimeout(url, init, timeoutMs) {
  const controller = new AbortController();
  const timer = setTimeout(() => controller.abort(), timeoutMs);
  try {
    return await fetch(url, { ...init, signal: controller.signal });
  } finally {
    clearTimeout(timer);
  }
}

function resolveBangumiArchiveTarget(env, route, url) {
  const rawOrigin = ((env && env.BGM_ARCHIVE_ORIGIN) || "").trim().replace(/\/+$/, "");
  if (!rawOrigin || !rawOrigin.startsWith("https://")) return null;
  if (route.kind !== "api") return null;
  if (BGM_PRIVATE_PATH_RE.test(url.pathname)) return null;
  const prefix = route.upstream === "https://next.bgm.tv" ? "/next" : "";
  return `${rawOrigin}${prefix}${url.pathname}${url.search}`;
}

async function fetchBangumiPublicOrigin({
  archiveTarget,
  archiveKey,
  officialURL,
  method,
  headers,
  body,
  timeoutMs,
}) {
  if (archiveTarget) {
    const archiveHeaders = new Headers(headers);
    archiveHeaders.delete("authorization");
    archiveHeaders.delete("cookie");
    if (archiveKey) archiveHeaders.set("x-doki-origin-key", archiveKey);
    try {
      const resp = await fetchWithTimeout(
        archiveTarget,
        { method, headers: archiveHeaders, body, redirect: "manual" },
        Math.min(timeoutMs, BGM_ARCHIVE_TIMEOUT_MS)
      );
      const originSource = resp.headers.get("x-doki-origin-source") || "";
      const ct = (resp.headers.get("content-type") || "").toLowerCase();
      if (resp.status === 200 && ct.includes("json")) {
        return resp;
      }
      if (resp.status === 404 && (originSource === "archive-404" || originSource === "live-404")) {
        return resp;
      }
    } catch {
      // Fall back to official Bangumi origin if the archive VPS is unreachable or restarting.
    }
  }
  return fetchWithTimeout(
    officialURL,
    { method, headers, body, redirect: "manual" },
    timeoutMs
  );
}

const PUBLIC_LIMITS = {
  "tmdb-api": { max: 60, windowMs: 60_000 },
  "tmdb-img": { max: 300, windowMs: 60_000 },
  "dandan-get": { max: 20, windowMs: 60_000 },
  "skip-get": { max: 60, windowMs: 60_000 },
};

const rateBuckets = new Map();

function timingSafeEqual(a, b) {
  if (typeof a !== "string" || typeof b !== "string") return false;
  const enc = new TextEncoder();
  const ab = enc.encode(a);
  const bb = enc.encode(b);
  if (ab.length !== bb.length || ab.length === 0) return false;
  let diff = 0;
  for (let i = 0; i < ab.length; i++) diff |= ab[i] ^ bb[i];
  return diff === 0;
}

function resolveRelayTier(request, env) {
  const providedKey = request.headers.get("x-doki-relay-key") || "";
  if (!providedKey) return null;
  if (env.RELAY_KEY && timingSafeEqual(providedKey, env.RELAY_KEY)) {
    return "personal";
  }
  if (env.PUBLIC_RELAY_KEY && timingSafeEqual(providedKey, env.PUBLIC_RELAY_KEY)) {
    return "public";
  }
  return null;
}

function checkPublicRateLimit(request, bucketName) {
  const rule = PUBLIC_LIMITS[bucketName];
  if (!rule) return true;
  const now = Date.now();
  if (rateBuckets.size > 2048) {
    for (const [k, entry] of rateBuckets.entries()) {
      if (entry.resetAt <= now) rateBuckets.delete(k);
    }
    if (rateBuckets.size > 2048) rateBuckets.clear();
  }
  const ip = request.headers.get("cf-connecting-ip") || "unknown";
  const key = `${ip}:${bucketName}`;
  const current = rateBuckets.get(key);
  if (!current || current.resetAt <= now) {
    rateBuckets.set(key, { count: 1, resetAt: now + rule.windowMs });
    return true;
  }
  if (current.count >= rule.max) {
    return false;
  }
  current.count += 1;
  return true;
}

function rateLimitResponse() {
  return new Response("Too Many Requests", {
    status: 429,
    headers: { "retry-after": "60", "cache-control": "no-store" },
  });
}

function canonicalSearch(searchParams) {
  const entries = [...searchParams.entries()].sort((a, b) =>
    a[0] === b[0] ? a[1].localeCompare(b[1]) : a[0].localeCompare(b[0])
  );
  const out = new URLSearchParams();
  for (const [k, v] of entries) out.append(k, v);
  const s = out.toString();
  return s ? "?" + s : "";
}

function buildResponse(
  upstreamResp,
  { cacheControl, cacheStatus, rewriteBangumiMap, upstreamOrigin, preserveSetCookie = false }
) {
  const headers = new Headers(upstreamResp.headers);
  if (!preserveSetCookie) headers.delete("set-cookie");
  headers.delete("x-doki-body-hash");
  headers.delete("x-doki-kv-written-at");
  if (cacheControl) headers.set("cache-control", cacheControl);
  if (cacheStatus) headers.set("x-doki-cache", cacheStatus);
  if (rewriteBangumiMap && upstreamOrigin && upstreamResp.status >= 300 && upstreamResp.status < 400) {
    const loc = headers.get("location");
    if (loc) {
      try {
        const parsed = new URL(loc, upstreamOrigin);
        const mapped = rewriteBangumiMap[parsed.hostname.toLowerCase()];
        if (mapped) {
          parsed.protocol = "https:";
          parsed.hostname = mapped;
          parsed.port = "";
          headers.set("location", parsed.toString());
        }
      } catch {}
    }
  }
  return new Response(upstreamResp.body, { status: upstreamResp.status, headers });
}

async function dandanSignature(appId, timestamp, path, appSecret) {
  const payload = new TextEncoder().encode(appId + String(timestamp) + path + appSecret);
  const digest = await crypto.subtle.digest("SHA-256", payload);
  const bytes = new Uint8Array(digest);
  let binary = "";
  for (let i = 0; i < bytes.length; i++) binary += String.fromCharCode(bytes[i]);
  return btoa(binary);
}

function isTrustedDandanRedirect(targetUrl) {
  if (targetUrl.protocol !== "https:") return false;
  if (targetUrl.username || targetUrl.password) return false;
  if (targetUrl.port && targetUrl.port !== "443") return false;
  const host = targetUrl.hostname.toLowerCase();
  return host === "dandanplay.net" || host.endsWith(".dandanplay.net");
}

async function fetchDandanFollowingRedirects(initialURL, init) {
  let currentURL = initialURL;
  let currentInit = init;
  const visited = new Set([currentURL]);
  let remaining = 3;

  while (true) {
    const resp = await fetch(currentURL, currentInit);
    if (![301, 302, 303, 307, 308].includes(resp.status)) {
      return resp;
    }
    const loc = resp.headers.get("location");
    if (!loc) return resp;
    let nextURL;
    try {
      nextURL = new URL(loc, currentURL);
    } catch {
      return new Response("Invalid Upstream Redirect", { status: 502 });
    }
    if (!isTrustedDandanRedirect(nextURL)) {
      return new Response("Untrusted Upstream Redirect", { status: 502 });
    }
    const nextStr = nextURL.toString();
    if (visited.has(nextStr) || remaining <= 0) {
      return new Response("Too Many Upstream Redirects", { status: 502 });
    }
    visited.add(nextStr);
    remaining -= 1;

    const redirectHeaders = new Headers();
    redirectHeaders.set("accept", "application/json");
    const ua = init.headers.get("user-agent");
    if (ua) redirectHeaders.set("user-agent", ua);

    currentURL = nextStr;
    currentInit = {
      method: "GET",
      headers: redirectHeaders,
      redirect: "manual",
    };
  }
}

async function handleDanmaku(request, url, env, ctx, tier, pathOverride = null) {
  if (tier === null) {
    return new Response("Forbidden", { status: 403 });
  }
  const path = pathOverride || url.pathname;
  const method = request.method.toUpperCase();

  let ttlSeconds = 0;
  if (method === "GET" || method === "HEAD") {
    if (DANDAN_MATCH_RE.test(path)) {
      ttlSeconds = 43_200; // 12h
    } else if (DANDAN_SEARCH_RE.test(path) || DANDAN_COMMENT_RE.test(path)) {
      ttlSeconds = 3_600; // 1h
    } else {
      return new Response("Forbidden", { status: 403 });
    }
  } else {
    return new Response("Method Not Allowed", { status: 405 });
  }

  if (tier === "public" && !checkPublicRateLimit(request, "dandan-get")) {
    return rateLimitResponse();
  }

  const appId = env.DANDANPLAY_APP_ID || "";
  const appSecret = env.DANDANPLAY_APP_SECRET || "";
  if (!appId || !appSecret) {
    return new Response("Dandanplay relay secret is not configured", { status: 503 });
  }

  const bypassCache = request.headers.get("x-doki-no-cache") === "1";
  const cache = caches.default;
  const canonicalURL = "https://api.dandanplay.net" + path + canonicalSearch(url.searchParams);
  const cacheReq = new Request(canonicalURL, { method: "GET" });

  if (method === "GET" && ttlSeconds > 0 && !bypassCache) {
    const cached = await cache.match(cacheReq);
    if (cached) {
      return buildResponse(cached, {
        cacheControl: `public, max-age=${ttlSeconds}`,
        cacheStatus: "HIT",
      });
    }
  }

  const timestamp = Math.floor(Date.now() / 1000);
  const signature = await dandanSignature(appId, timestamp, path, appSecret);
  const headers = new Headers();
  headers.set("accept", "application/json");
  headers.set("x-appid", appId);
  headers.set("x-timestamp", String(timestamp));
  headers.set("x-signature", signature);
  const ua = request.headers.get("user-agent");
  headers.set("user-agent", ua || "Doki/1.0");

  const upstreamURL = "https://api.dandanplay.net" + path + url.search;
  const init = { method, headers, redirect: "manual" };
  const upstream = await fetchDandanFollowingRedirects(upstreamURL, init);

  if (method === "GET" && ttlSeconds > 0 && !bypassCache && upstream.status === 200) {
    const ct = (upstream.headers.get("content-type") || "").toLowerCase();
    if (ct.includes("json")) {
      const clonedText = await upstream.clone().text();
      let cacheable = true;
      try {
        const parsed = JSON.parse(clonedText);
        if (parsed && parsed.success === false) {
          cacheable = false;
        }
      } catch {
        cacheable = false;
      }
      if (cacheable) {
        const toCache = new Response(clonedText, {
          status: 200,
          headers: {
            "content-type": upstream.headers.get("content-type") || "application/json; charset=utf-8",
            "cache-control": `public, max-age=${ttlSeconds}`,
          },
        });
        ctx.waitUntil(cache.put(cacheReq, toCache));
        return new Response(clonedText, {
          status: 200,
          headers: {
            "content-type": upstream.headers.get("content-type") || "application/json; charset=utf-8",
            "cache-control": `public, max-age=${ttlSeconds}`,
            "x-doki-cache": "MISS",
          },
        });
      }
    }
  }

  return buildResponse(upstream, { cacheControl: "no-store", cacheStatus: "BYPASS" });
}

async function handleSkipCommunity(request, url, ctx, tier) {
  if (request.method !== "GET" && request.method !== "HEAD") {
    return new Response("Method Not Allowed", { status: 405 });
  }
  if (tier === "public" && !checkPublicRateLimit(request, "skip-get")) {
    return rateLimitResponse();
  }

  let upstreamBase = null;
  let upstreamPath = null;
  let ttlSeconds = 86_400; // 24h for skip timestamps
  if (SKIP_THEINTRODB_RE.test(url.pathname)) {
    upstreamBase = "https://api.theintrodb.org";
    upstreamPath = url.pathname.slice("/skip/theintrodb".length);
  } else if (SKIP_ARM_RE.test(url.pathname)) {
    upstreamBase = "https://arm.haglund.dev";
    upstreamPath = "/api" + url.pathname.slice("/skip/arm".length);
    ttlSeconds = 604_800; // 7d for TMDB->MAL season mappings
  } else if (SKIP_ANISKIP_RE.test(url.pathname)) {
    upstreamBase = "https://api.aniskip.com";
    upstreamPath = url.pathname.slice("/skip/aniskip".length);
  } else {
    return new Response("Forbidden", { status: 403 });
  }

  const canonicalURL = upstreamBase + upstreamPath + canonicalSearch(url.searchParams);
  const cache = caches.default;
  const cacheReq = new Request(canonicalURL, { method: "GET" });
  const bypassCache = request.headers.get("x-doki-no-cache") === "1";

  if (request.method === "GET" && !bypassCache) {
    const cached = await cache.match(cacheReq);
    if (cached) {
      return buildResponse(cached, {
        cacheControl: `public, max-age=${ttlSeconds}`,
        cacheStatus: "HIT",
      });
    }
  }

  const headers = new Headers();
  headers.set("accept", "application/json");
  headers.set("user-agent", "Doki/1.0");

  let upstream;
  try {
    upstream = await fetchWithTimeout(
      upstreamBase + upstreamPath + url.search,
      { method: request.method, headers, redirect: "manual" },
      SKIP_UPSTREAM_TIMEOUT_MS
    );
  } catch {
    return new Response("Bad Gateway", {
      status: 502,
      headers: { "cache-control": "no-store", "x-doki-cache": "ERROR" },
    });
  }

  if (request.method === "GET" && !bypassCache && upstream.status === 200) {
    const ct = (upstream.headers.get("content-type") || "").toLowerCase();
    if (ct.includes("json")) {
      const toCache = buildResponse(upstream.clone(), {
        cacheControl: `public, max-age=${ttlSeconds}`,
      });
      ctx.waitUntil(cache.put(cacheReq, toCache));
      return buildResponse(upstream, {
        cacheControl: `public, max-age=${ttlSeconds}`,
        cacheStatus: "MISS",
      });
    }
  }

  return buildResponse(upstream, { cacheControl: "no-store", cacheStatus: "BYPASS" });
}

async function handleTMDB(request, url, env, ctx, tier) {
  if (tier === null) {
    return new Response("Forbidden", { status: 403 });
  }

  if (url.pathname.startsWith("/dandan/api/v2/")) {
    return handleDanmaku(
      request,
      url,
      env,
      ctx,
      tier,
      url.pathname.slice("/dandan".length)
    );
  }

  if (url.pathname.startsWith("/skip/")) {
    return handleSkipCommunity(request, url, ctx, tier);
  }

  if (request.method !== "GET" && request.method !== "HEAD") {
    return new Response("Method Not Allowed", { status: 405 });
  }

  if (TMDB_IMG_RE.test(url.pathname) && !url.search) {
    if (tier === "public" && !checkPublicRateLimit(request, "tmdb-img")) {
      return rateLimitResponse();
    }
    const canonicalURL = "https://image.tmdb.org" + url.pathname;
    const cache = caches.default;
    const cacheReq = new Request(canonicalURL, { method: "GET" });
    if (request.method === "GET") {
      const cached = await cache.match(cacheReq);
      if (cached) {
        return buildResponse(cached, {
          cacheControl: "public, max-age=2592000, immutable",
          cacheStatus: "HIT",
        });
      }
    }
    const headers = new Headers();
    const accept = request.headers.get("accept");
    headers.set("accept", accept || "image/*,*/*;q=0.8");
    const upstream = await fetch(canonicalURL, { method: request.method, headers, redirect: "manual" });
    const ct = upstream.headers.get("content-type") || "";
    if (request.method === "GET" && upstream.status === 200 && ct.startsWith("image/")) {
      const toCache = buildResponse(upstream.clone(), {
        cacheControl: "public, max-age=2592000, immutable",
      });
      ctx.waitUntil(cache.put(cacheReq, toCache));
      return buildResponse(upstream, {
        cacheControl: "public, max-age=2592000, immutable",
        cacheStatus: "MISS",
      });
    }
    return buildResponse(upstream, { cacheControl: "no-store", cacheStatus: "BYPASS" });
  }

  if (TMDB_API_RE.test(url.pathname)) {
    if (tier === "public" && !checkPublicRateLimit(request, "tmdb-api")) {
      return rateLimitResponse();
    }
    const clientAuth = request.headers.get("authorization") || "";
    const serverToken = env.TMDB_READ_ACCESS_TOKEN || "";
    let effectiveAuth = "";
    if (clientAuth.startsWith("Bearer ") && clientAuth.length >= 16) {
      effectiveAuth = clientAuth;
    } else if (serverToken) {
      effectiveAuth = "Bearer " + serverToken;
    } else {
      return new Response("TMDB relay secret is not configured", { status: 503 });
    }

    const isConfig = url.pathname === "/3/configuration";
    const bypassCache = isConfig || request.headers.get("x-doki-no-cache") === "1";
    const upstreamURL = "https://api.themoviedb.org" + url.pathname + url.search;
    const cache = caches.default;
    const cacheURL = "https://api.themoviedb.org" + url.pathname + canonicalSearch(url.searchParams);
    const cacheReq = new Request(cacheURL, { method: "GET" });

    if (request.method === "GET" && !bypassCache) {
      const cached = await cache.match(cacheReq);
      if (cached) {
        return buildResponse(cached, { cacheControl: "public, max-age=86400", cacheStatus: "HIT" });
      }
    }

    const headers = new Headers();
    headers.set("authorization", effectiveAuth);
    headers.set("accept", "application/json");
    const ua = request.headers.get("user-agent");
    if (ua) headers.set("user-agent", ua);

    const upstream = await fetch(upstreamURL, { method: request.method, headers, redirect: "manual" });
    if (request.method === "GET" && !bypassCache && upstream.status === 200) {
      const toCache = buildResponse(upstream.clone(), { cacheControl: "public, max-age=86400" });
      ctx.waitUntil(cache.put(cacheReq, toCache));
      return buildResponse(upstream, { cacheControl: "public, max-age=86400", cacheStatus: "MISS" });
    }
    return buildResponse(upstream, { cacheControl: "no-store", cacheStatus: "BYPASS" });
  }

  return new Response("Forbidden", { status: 403 });
}

function buildBangumiConfig(env) {
  const root = (env.BGM_ROOT_HOST || "").trim().toLowerCase();
  if (!root) return null;
  const hosts = {
    [`api.${root}`]: { upstream: "https://api.bgm.tv", kind: "api" },
    [`next.${root}`]: { upstream: "https://next.bgm.tv", kind: "api" },
    [`lain.${root}`]: { upstream: "https://lain.bgm.tv", kind: "image" },
    [root]: { upstream: "https://bgm.tv", kind: "site" },
  };
  const redirectMap = {
    "bgm.tv": root,
    "api.bgm.tv": `api.${root}`,
    "next.bgm.tv": `next.${root}`,
    "lain.bgm.tv": `lain.${root}`,
  };
  return { root, hosts, redirectMap };
}

async function handleBangumi(request, url, route, redirectMap, rootHost, ctx, env) {
  const isLoginTokenEndpoint =
    url.hostname.toLowerCase() === `next.${rootHost}` && BGM_LOGIN_TOKEN_RE.test(url.pathname);
  if (route.kind === "image") {
    if (request.method !== "GET" && request.method !== "HEAD") {
      return new Response("Method Not Allowed", { status: 405 });
    }
    if (!BGM_IMG_RE.test(url.pathname)) {
      return new Response("Forbidden", { status: 403 });
    }
  } else if (route.kind === "api") {
    if (!BGM_API_RE.test(url.pathname) && !isLoginTokenEndpoint) {
      return new Response("Forbidden", { status: 403 });
    }
  } else if (route.kind === "site") {
    if (!BGM_SITE_RE.test(url.pathname)) {
      return new Response("Forbidden", { status: 403 });
    }
  }

  const upstreamURL = route.upstream + url.pathname + url.search;
  const auth = request.headers.get("authorization");
  const cookie = request.headers.get("cookie");
  const bypassCache = request.headers.get("x-doki-no-cache") === "1";
  const isCacheableGet =
    request.method === "GET" &&
    !auth &&
    !cookie &&
    !isLoginTokenEndpoint &&
    (route.kind === "image" || route.kind === "api");
  const isCandidateSearchPost =
    request.method === "POST" &&
    !auth &&
    !cookie &&
    route.kind === "api" &&
    (url.pathname === "/v0/search/subjects" ||
      url.pathname === "/v0/search/persons" ||
      url.pathname === "/v0/search/characters");

  let bufferedPostBody = null;
  let postCacheHash = null;
  if (isCandidateSearchPost) {
    try {
      const rawText = await request.text();
      if (rawText.length > 0 && rawText.length <= BGM_POST_CACHE_MAX_BYTES) {
        const parsed = JSON.parse(rawText);
        bufferedPostBody = rawText;
        postCacheHash = await sha256Hex(JSON.stringify(canonicalizeJSON(parsed)));
      } else {
        bufferedPostBody = rawText;
      }
    } catch {
      bufferedPostBody = null;
      postCacheHash = null;
    }
  }
  const isCacheableSearchPost = isCandidateSearchPost && postCacheHash !== null;
  const isCacheableApi = (isCacheableGet && route.kind === "api") || isCacheableSearchPost;
  const isCacheableRequest = isCacheableGet || isCacheableSearchPost;
  const freshTTL = bgmFreshSeconds(url.pathname);
  const archiveTarget = isCacheableApi ? resolveBangumiArchiveTarget(env, route, url) : null;
  const archiveKey = ((env && env.BGM_ARCHIVE_ORIGIN_KEY) || "").trim();

  const forwardSessionHeaders = route.kind === "site" || isLoginTokenEndpoint;
  const headerNames = ["user-agent", "authorization", "accept", "content-type", "accept-language"];
  if (forwardSessionHeaders) {
    headerNames.push("cookie", "origin", "referer", "sec-fetch-site");
  }
  const headers = new Headers();
  for (const name of headerNames) {
    const val = request.headers.get(name);
    if (val) headers.set(name, val);
  }

  const cache = caches.default;
  const cacheParams = new URLSearchParams(url.searchParams);
  if (isCacheableApi) {
    cacheParams.set("__doki_cv", "3");
  }
  if (isCacheableSearchPost) {
    cacheParams.set("__doki_post_sha256", postCacheHash);
  }
  const cacheURL = route.upstream + url.pathname + canonicalSearch(cacheParams);
  const cacheReq = new Request(cacheURL, { method: "GET" });
  // When a self-hosted archive origin is configured, it already provides unlimited
  // persistent L2 storage; skip Cloudflare KV so free-tier daily KV write quotas are not consumed.
  const useKV = Boolean(isCacheableApi && !archiveTarget && env && env.BGM_CACHE);
  const kvKey = useKV ? "bgm:v3:" + (await sha256Hex(cacheURL)) : null;
  let cached = null;
  let kvEntry = null;
  let cacheSource = "edge";
  if (isCacheableRequest) {
    cached = await cache.match(cacheReq);
    if (!cached && kvKey) {
      kvEntry = await readBangumiKV(env, kvKey);
      if (kvEntry) {
        cacheSource = "kv";
        cached = new Response(kvEntry.text, {
          status: 200,
          headers: {
            "content-type": kvEntry.contentType,
            "cache-control": `public, max-age=${BGM_API_STALE_SECONDS}`,
            "x-doki-cached-at": String(kvEntry.cachedAt),
            ...(kvEntry.hash ? { "x-doki-body-hash": kvEntry.hash } : {}),
            ...(kvEntry.cachedAt > 0 ? { "x-doki-kv-written-at": String(kvEntry.cachedAt) } : {}),
          },
        });
        if (ctx && typeof ctx.waitUntil === "function") {
          ctx.waitUntil(cache.put(cacheReq, cached.clone()));
        }
      }
    }
    if (cached && !bypassCache) {
      if (route.kind === "image") {
        return buildResponse(cached, {
          cacheControl: "public, max-age=2592000, immutable",
          cacheStatus: "HIT",
          rewriteBangumiMap: redirectMap,
          upstreamOrigin: route.upstream,
        });
      }
      const cachedAt = Number(cached.headers.get("x-doki-cached-at") || "0");
      const nowSeconds = Math.floor(Date.now() / 1000);
      const ageSeconds = cachedAt ? nowSeconds - cachedAt : Number.POSITIVE_INFINITY;
      if (ageSeconds < freshTTL) {
        return buildResponse(cached, {
          cacheControl: `public, max-age=${freshTTL}`,
          cacheStatus: cacheSource === "kv" ? "HIT-KV" : "HIT",
          rewriteBangumiMap: redirectMap,
          upstreamOrigin: route.upstream,
        });
      }
      if (isCacheableApi && ctx && typeof ctx.waitUntil === "function") {
        const existingKVMeta = extractKVMetaFromCached(cached, kvEntry);
        const refreshTask = (async () => {
          try {
            const upstream = await fetchBangumiPublicOrigin({
              archiveTarget,
              archiveKey,
              officialURL: upstreamURL,
              method: isCacheableSearchPost ? "POST" : "GET",
              headers,
              body: isCacheableSearchPost ? bufferedPostBody : undefined,
              timeoutMs: BGM_BACKGROUND_TIMEOUT_MS,
            });
            if (upstream.status !== 200) return;
            const rawCT = upstream.headers.get("content-type") || "application/json; charset=utf-8";
            if (!rawCT.toLowerCase().includes("json")) return;
            const text = await upstream.text();
            let parsedRefresh;
            try {
              parsedRefresh = JSON.parse(text);
            } catch {
              return;
            }
            if (isCacheableSearchPost && parsedRefresh && Array.isArray(parsedRefresh.data) && parsedRefresh.data.length === 0) {
              return;
            }
            const partialImages = upstream.headers.get("x-doki-partial-images") === "1";
            const refreshedAt = Math.floor(Date.now() / 1000);
            const bodyHash = kvKey && !partialImages ? (await sha256Hex(text)).slice(0, 16) : "";
            let kvWrittenAt = existingKVMeta ? existingKVMeta.cachedAt : 0;
            if (kvKey && !partialImages) {
              const wrote = await writeBangumiKV(
                env,
                kvKey,
                text,
                rawCT,
                refreshedAt,
                existingKVMeta,
                url.pathname,
                bodyHash
              );
              if (wrote) kvWrittenAt = refreshedAt;
            }
            const toCache = new Response(text, {
              status: 200,
              headers: {
                "content-type": rawCT,
                "cache-control": `public, max-age=${partialImages ? 60 : BGM_API_STALE_SECONDS}`,
              },
            });
            toCache.headers.set("x-doki-cached-at", String(refreshedAt));
            if (bodyHash) toCache.headers.set("x-doki-body-hash", bodyHash);
            if (kvWrittenAt > 0) toCache.headers.set("x-doki-kv-written-at", String(kvWrittenAt));
            await cache.put(cacheReq, toCache);
          } catch {
            // Background refresh failures never disturb the stale response.
          }
        })();
        ctx.waitUntil(refreshTask);
        return buildResponse(cached, {
          cacheControl: "public, max-age=60",
          cacheStatus: "STALE-REVALIDATING",
          rewriteBangumiMap: redirectMap,
          upstreamOrigin: route.upstream,
        });
      }
    }
  }

  const hasBody = request.method !== "GET" && request.method !== "HEAD";
  const upstreamBody = isCandidateSearchPost && bufferedPostBody !== null
    ? bufferedPostBody
    : (hasBody ? request.body : undefined);
  const serveStale = (reason) => {
    const staleResp = buildResponse(cached, {
      cacheControl: "public, max-age=60",
      cacheStatus: "STALE",
      rewriteBangumiMap: redirectMap,
      upstreamOrigin: route.upstream,
    });
    staleResp.headers.set("x-doki-stale-reason", reason);
    return staleResp;
  };

  let upstream;
  try {
    upstream = isCacheableApi
      ? await fetchBangumiPublicOrigin({
          archiveTarget,
          archiveKey,
          officialURL: upstreamURL,
          method: request.method,
          headers,
          body: upstreamBody,
          timeoutMs: BGM_UPSTREAM_TIMEOUT_MS,
        })
      : await fetchWithTimeout(
          upstreamURL,
          {
            method: request.method,
            headers,
            body: upstreamBody,
            redirect: "manual",
          },
          BGM_UPSTREAM_TIMEOUT_MS
        );
  } catch {
    if (isCacheableApi && cached) {
      return serveStale("upstream-error");
    }
    return new Response("Bad Gateway", {
      status: 502,
      headers: { "cache-control": "no-store", "x-doki-cache": "ERROR" },
    });
  }

  if (isCacheableApi) {
    const rawCT = upstream.headers.get("content-type") || "";
    const ct = rawCT.toLowerCase();
    let validText = null;
    let isEmptySearchPayload = false;
    if (upstream.status === 200 && ct.includes("json")) {
      const text = await upstream.clone().text();
      try {
        const parsed = JSON.parse(text);
        validText = text;
        if (isCacheableSearchPost && parsed && Array.isArray(parsed.data) && parsed.data.length === 0) {
          isEmptySearchPayload = true;
        }
      } catch {
        validText = null;
      }
    }
    if (validText !== null) {
      if (isEmptySearchPayload) {
        return buildResponse(upstream, {
          cacheControl: "no-store",
          cacheStatus: "BYPASS-EMPTY",
          rewriteBangumiMap: redirectMap,
          upstreamOrigin: route.upstream,
        });
      }
      const partialImages = upstream.headers.get("x-doki-partial-images") === "1";
      const savedAt = Math.floor(Date.now() / 1000);
      const effectiveCT = rawCT || "application/json; charset=utf-8";
      const effectiveTTL = partialImages ? 30 : freshTTL;
      const existingKVMeta = extractKVMetaFromCached(cached, kvEntry);
      const persistTask = (async () => {
        const bodyHash = kvKey && !partialImages ? (await sha256Hex(validText)).slice(0, 16) : "";
        let kvWrittenAt = existingKVMeta ? existingKVMeta.cachedAt : 0;
        if (kvKey && !partialImages) {
          const wrote = await writeBangumiKV(
            env,
            kvKey,
            validText,
            effectiveCT,
            savedAt,
            existingKVMeta,
            url.pathname,
            bodyHash
          );
          if (wrote) kvWrittenAt = savedAt;
        }
        const toCache = new Response(validText, {
          status: 200,
          headers: {
            "content-type": effectiveCT,
            "cache-control": `public, max-age=${partialImages ? 60 : BGM_API_STALE_SECONDS}`,
          },
        });
        toCache.headers.set("x-doki-cached-at", String(savedAt));
        if (bodyHash) toCache.headers.set("x-doki-body-hash", bodyHash);
        if (kvWrittenAt > 0) toCache.headers.set("x-doki-kv-written-at", String(kvWrittenAt));
        await cache.put(cacheReq, toCache);
      })();
      ctx.waitUntil(persistTask);
      return buildResponse(upstream, {
        cacheControl: `public, max-age=${effectiveTTL}`,
        cacheStatus: cached ? "REVALIDATED" : "MISS",
        rewriteBangumiMap: redirectMap,
        upstreamOrigin: route.upstream,
      });
    }
    const invalidJson = upstream.status === 200;
    if (cached && (upstream.status >= 500 || upstream.status === 429 || invalidJson)) {
      const reason = upstream.status === 200 ? "upstream-non-json" : `upstream-${upstream.status}`;
      return serveStale(reason);
    }
  } else if (isCacheableGet && route.kind === "image" && upstream.status === 200) {
    const ct = upstream.headers.get("content-type") || "";
    if (ct.startsWith("image/")) {
      const toCache = buildResponse(upstream.clone(), { cacheControl: "public, max-age=2592000, immutable" });
      ctx.waitUntil(cache.put(cacheReq, toCache));
      return buildResponse(upstream, { cacheControl: "public, max-age=2592000, immutable", cacheStatus: "MISS" });
    }
  }

  return buildResponse(upstream, {
    cacheControl: route.kind === "site" ? undefined : "no-store",
    cacheStatus: "BYPASS",
    rewriteBangumiMap: redirectMap,
    upstreamOrigin: route.upstream,
    preserveSetCookie: forwardSessionHeaders,
  });
}

export default {
  async fetch(request, env, ctx) {
    const url = new URL(request.url);
    const host = url.hostname.toLowerCase();
    const tmdbHost = (env.TMDB_HOST || "").trim().toLowerCase();
    const dandanHost = (env.DANDAN_HOST || "").trim().toLowerCase();

    if (url.pathname === "/robots.txt" && (request.method === "GET" || request.method === "HEAD")) {
      return new Response("User-agent: *\nDisallow: /\n", {
        status: 200,
        headers: {
          "content-type": "text/plain; charset=utf-8",
          "cache-control": "public, max-age=86400",
        },
      });
    }

    if (tmdbHost && host === tmdbHost) {
      const tier = resolveRelayTier(request, env);
      return handleTMDB(request, url, env, ctx, tier);
    }
    if (dandanHost && host === dandanHost) {
      const tier = resolveRelayTier(request, env);
      return handleDanmaku(request, url, env, ctx, tier);
    }
    const bgmConfig = buildBangumiConfig(env);
    if (bgmConfig && bgmConfig.hosts[host]) {
      return handleBangumi(request, url, bgmConfig.hosts[host], bgmConfig.redirectMap, bgmConfig.root, ctx, env);
    }
    return new Response("Not Found", { status: 404 });
  },
};
