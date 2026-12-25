import { describe, expect, it } from "vitest";
import { CatalogService } from "../src/metadata/catalog.js";
import { TmdbConfig } from "../src/config/config.js";
import type { FetchTransport } from "../src/providers/types.js";
import { createApp } from "../src/api/app.js";
import { testConfig } from "./helpers/test-config.js";

function transport(handler: (url: URL, options: Parameters<FetchTransport["fetch"]>[1]) => unknown): FetchTransport {
  return {
    async fetch(url, options) { return { response: new Response(JSON.stringify(handler(new URL(url), options)), { headers: { "content-type": "application/json" } }), finalUrl: new URL(url) }; },
    async readText(response) { return response.text(); }
  };
}
const subject = { id: 42, type: 2, name: "Test anime", name_cn: "测试动画", date: "2026-10-01", platform: "TV" };
const token = "self-made-test-token-never-a-real-secret";

describe("public metadata and optional artwork", () => {
  it("routes people through fixed public origins and validates IDs", async () => {
    const service = new CatalogService({ artworkMap: null, transport: transport((url, options) => {
      expect(url.origin).toBe("https://api.bgm.tv");
      expect(options.headers?.Authorization).toBeUndefined();
      if (url.pathname.endsWith("/subjects")) return [{ id: 42, type: 2, name: "作品", staff: "配音" }];
      if (url.pathname.endsWith("/persons")) return [{ id: 9, name: "声优", images: null, subject_id: 42, subject_name: "作品", subject_name_cn: "作品中文", subject_type: 2, staff: "主角" }];
      if (url.pathname.endsWith("/characters")) return [{ id: 8, name: "角色", images: null, subject_id: 42, subject_name: "作品", subject_name_cn: "作品中文", subject_type: 2, staff: "主角" }];
      return { id: 7, name: "人物", summary: "简介", images: null };
    }) });
    const app = createApp({ config: testConfig(), catalog: service, readiness: { async check() { throw new Error("not used"); } } });
    try {
      for (const kind of ["persons", "characters"]) {
        expect((await app.inject({ method: "GET", url: `/v1/${kind}/7` })).json()).toMatchObject({ name: "人物", summary: "简介" });
        expect((await app.inject({ method: "GET", url: `/v1/${kind}/7/subjects` })).json()).toHaveLength(1);
        expect((await app.inject({ method: "GET", url: `/v1/${kind}/-1` })).statusCode).toBe(400);
      }
      expect((await app.inject({ method: "GET", url: "/v1/characters/7/persons" })).json()[0]).toMatchObject({ name: "声优", subject_id: 42, subject_name_cn: "作品中文", subject_type: 2, staff: "主角" });
      expect((await app.inject({ method: "GET", url: "/v1/persons/7/characters" })).json()[0]).toMatchObject({ id: 8, name: "角色", subject_id: 42, subject_name_cn: "作品中文", subject_type: 2, staff: "主角" });
    } finally { await app.close(); }
  });
  it("rejects malformed profiles", async () => {
    const service = new CatalogService({ artworkMap: null, transport: transport(() => ({ id: 7, summary: 123 })) });
    await expect(service.person(7, "persons")).rejects.toThrow();
  });
  it("does not touch TMDB or require credentials for the catalog", async () => {
    let calls = 0;
    const service = new CatalogService({ artworkMap: null, transport: transport(url => { calls++; expect(url.origin).toBe("https://api.bgm.tv"); return subject; }) });
    expect(await service.artwork(42)).toEqual({ state: "notConfigured", candidates: [], selected: null });
    expect(calls).toBe(0);
    await Promise.all([service.subject(42), service.subject(42)]);
    expect(calls).toBe(1); // one in-flight request, not two competing refreshes
  });
  it("sends real search JSON and never sends TMDB credentials to Bangumi", async () => {
    const service = new CatalogService({ artworkMap: null, tmdb: new TmdbConfig(token), transport: transport((url, options) => {
      expect(url.origin).toBe("https://api.bgm.tv"); expect(options.headers?.Authorization).toBeUndefined();
      expect(options.method).toBe("POST");
      expect(JSON.parse(options.body!)).toMatchObject({ keyword: "测试", filter: { type: [2], nsfw: false } });
      expect(url.searchParams.get("offset")).toBe("24");
      return { total: 1, data: [subject] };
    }) });
    expect((await service.search("测试", 24)).data).toHaveLength(1);
  });
  it("preserves homepage trending order, filters unsafe entries and shares cached requests", async () => {
    let calls = 0;
    const service = new CatalogService({ artworkMap: null, transport: transport((url, options) => {
      calls++;
      expect(options.headers?.Authorization).toBeUndefined();
      expect(options.method).toBe("GET");
      if (url.hostname === "next.bgm.tv") {
        expect(url.pathname).toBe("/p1/trending/subjects");
        expect(url.searchParams.get("type")).toBe("2");
        return { data: [subject, subject, { ...subject, id: 43, nsfw: true }, { ...subject, id: 44, type: 1 }, { ...subject, id: 45 }].map(subject => ({ subject, count: 10 })) };
      }
      expect(url.origin).toBe("https://api.bgm.tv");
      return { ...subject, id: Number(url.pathname.split("/").pop()) };
    }) });
    const [first, second] = await Promise.all([service.popular(), service.popular()]);
    expect(first.data.map(item => item.id)).toEqual([42, 45]);
    expect(second).toEqual(first);
    const app = createApp({ config: testConfig(), catalog: service, readiness: { async check() { throw new Error("not used"); } } });
    try {
      const response = await app.inject({ method: "GET", url: "/v1/popular" });
      expect(response.statusCode).toBe(200);
      expect(response.json().data.map((item: { id: number }) => item.id)).toEqual([42, 45]);
      expect(calls).toBe(3);
    } finally { await app.close(); }
  });
  it("loads eight homepage entries and preserves real watching statistics", async () => {
    const service = new CatalogService({ artworkMap: null, transport: transport(url => {
      if (url.hostname === "next.bgm.tv") return { data: Array.from({ length: 10 }, (_, index) => ({ subject: { ...subject, id: index + 1 } })) };
      const id = Number(url.pathname.split("/").pop());
      return { ...subject, id, collection: { doing: id * 100 } };
    }) });
    const page = await service.popular();
    expect(page.data.map(item => item.id)).toEqual([1,2,3,4,5,6,7,8]);
    expect(page.data[7]?.collection?.doing).toBe(800);
  });
  it("keeps editorial scope, raw offsets and cache identities on later pages", async () => {
    const offsets: string[] = [];
    const service = new CatalogService({ artworkMap: null, transport: transport((url, options) => {
      expect(url.searchParams.get("limit")).toBe("24");
      offsets.push(url.searchParams.get("offset")!);
      expect(JSON.parse(options.body!)).toMatchObject({ filter: { tag: ["科幻"], rating: [">=7"] } });
      return { total: 80, data: [subject, { ...subject, id: 43, nsfw: true }] };
    }) });
    const app = createApp({ config: testConfig(), catalog: service, readiness: { async check() { throw new Error("unused"); } } });
    const payload = { keyword: "", sort: "score", filter: { type: [2], nsfw: false, tag: ["科幻"], rating: [">=7"] } };
    try {
      for (const offset of [0,24,24]) {
        const response = await app.inject({ method: "POST", url: `/v1/discover/search?limit=24&offset=${offset}`, payload });
        expect(response.statusCode).toBe(200);
        expect(response.json().sourceIDs).toEqual([42,43]);
        expect(response.json().data.map((s: {id:number}) => s.id)).toEqual([42]);
      }
      expect(offsets).toEqual(["0","24"]);
      for (const query of ["offset=-1", "offset=1000", "limit=81", "url=http://127.0.0.1"]) {
        expect((await app.inject({ method: "POST", url: `/v1/discover/search?${query}`, payload })).statusCode).toBe(400);
      }
    } finally { await app.close(); }
  });
  it("does not substitute a heat search when homepage trending is empty", async () => {
    let calls = 0;
    const service = new CatalogService({ artworkMap: null, transport: transport(url => {
      calls++; expect(url.hostname).toBe("next.bgm.tv"); return { data: [] };
    }) });
    await expect(service.popular()).rejects.toThrow();
    expect(calls).toBe(1);
  });
  it("bounds discovery filters, caches reads and keeps the whole quarter", async () => {
    const bodies: unknown[] = [];
    const service = new CatalogService({ artworkMap: null, transport: transport((url, options) => {
      if (url.pathname.endsWith("/subjects/42/subjects")) return [{ id: 41, type: 2, name: "Self-made prequel", relation: "前传" }];
      expect(url.pathname).toBe("/v0/search/subjects");
      expect(url.searchParams.get("limit")).toBe("80");
      expect(options.headers?.Authorization).toBeUndefined();
      bodies.push(JSON.parse(options.body!));
      return { total: 2, data: [subject, { ...subject, id: 43, nsfw: true }] };
    }) });
    const app = createApp({ config: testConfig(), catalog: service, readiness: { async check() { throw new Error("unused"); } } });
    try {
      const query = { keyword: "", sort: "score", filter: { type: [2], nsfw: false, rating: [">=7"], rating_count: [">=200", "<5000"] } };
      for (let i = 0; i < 2; i++) {
        const response = await app.inject({ method: "POST", url: "/v1/discover/search", payload: query });
        expect(response.statusCode).toBe(200); expect(response.json().data.map((s: {id: number}) => s.id)).toEqual([42]);
      }
      expect(bodies).toHaveLength(1);
      for (const invalid of [{ ...query, url: "http://127.0.0.1" }, { ...query, filter: { ...query.filter, nsfw: true } }, { ...query, filter: { ...query.filter, tag: ["a", "b"] } }]) {
        expect((await app.inject({ method: "POST", url: "/v1/discover/search", payload: invalid })).statusCode).toBe(400);
      }
      expect((await app.inject({ method: "GET", url: "/v1/subjects/42/relations" })).json()[0].relation).toBe("前传");
      await service.picks();
      const last = bodies.at(-1) as { filter: { air_date: string[] } };
      const [start, end] = last.filter.air_date;
      const from = new Date(start!.slice(2)), to = new Date(end!.slice(1));
      expect((to.getUTCFullYear() - from.getUTCFullYear()) * 12 + to.getUTCMonth() - from.getUTCMonth()).toBe(3);
    } finally { await app.close(); }
  });
  it("browses actual directory pages and preserves cursor metadata while hiding unsafe entries", async () => {
    const service = new CatalogService({ artworkMap: null, transport: transport((url, options) => {
      expect(url.pathname).toBe("/v0/subjects"); expect(url.searchParams.get("offset")).toBe("24");
      expect(url.searchParams.get("year")).toBe("2026"); expect(options.headers?.Authorization).toBeUndefined();
      return { total: 100, data: [subject, { ...subject, id: 43, nsfw: true }] };
    }) });
    const app = createApp({ config: testConfig(), catalog: service, readiness: { async check() { throw new Error("unused"); } } });
    try {
      const result = await app.inject({ method: "GET", url: "/v1/catalog/browse?sort=date&year=2026&offset=24&limit=24" });
      expect(result.statusCode).toBe(200); expect(result.json().data.map((s: {id:number}) => s.id)).toEqual([42]);
      expect(result.json().sourceIDs).toEqual([42,43]); expect(result.json().sourceYear).toBe(2026);
      for (const query of ["offset=-1", "limit=99999", "sort=anything", "year=0", "url=http://127.0.0.1"]) {
        expect((await app.inject({ method: "GET", url: `/v1/catalog/browse?${query}` })).statusCode).toBe(400);
      }
    } finally { await app.close(); }
  });
  it("keeps movie and TV identities distinct and only selects an exact unambiguous match", async () => {
    const movie = { ...subject, platform: "剧场版" };
    const service = new CatalogService({ artworkMap: null, tmdb: new TmdbConfig(token), transport: transport((url, options) => {
      if (url.origin === "https://api.bgm.tv") return movie;
      expect(options.headers?.Authorization).toBe(`Bearer ${token}`);
      expect(url.pathname).toBe("/3/search/movie");
      return { results: [{ id: 13, title: "测试动画", original_title: "Test anime", release_date: "2026-10-01", genre_ids: [16], backdrop_path: "/Example123.jpg" }] };
    }) });
    const result = await service.artwork(42);
    expect(result.selected).toMatchObject({ mediaType: "movie", id: 13, backdropURL: "/v1/artwork/tmdb/Example123.jpg" });
    expect(JSON.stringify(result)).not.toContain(token);
  });
  it("does not auto-select ambiguous titles or a title from another year", async () => {
    const service = new CatalogService({ artworkMap: null, tmdb: new TmdbConfig(token), transport: transport(url => {
      if (url.origin === "https://api.bgm.tv") return subject;
      return { results: [1,2,3].map(id => ({ id, name: "测试动画", original_name: "Test anime", first_air_date: id === 3 ? "2025-01-01" : "2026-01-01", genre_ids: [16], backdrop_path: "/Sample.jpg" })) };
    }) });
    const result = await service.artwork(42);
    expect(result.candidates).toHaveLength(3);
    expect(result.selected).toBeNull();
    expect(result.candidates.find(c => c.id === 3)?.exactMatch).toBe(false);
  });
  it("keeps valid TMDB backdrop names containing hyphens and underscores", async () => {
    const service = new CatalogService({ artworkMap: null, tmdb: new TmdbConfig(token), transport: transport(url => {
      if (url.origin === "https://api.bgm.tv") return subject;
      return { results: [{ id: 13, name: "测试动画", original_name: "Test anime", first_air_date: "2026-10-01", genre_ids: [16], backdrop_path: "/Sample_123-abc.jpg" }] };
    }) });
    expect((await service.artwork(42)).selected?.backdropURL).toBe("/v1/artwork/tmdb/Sample_123-abc.jpg");
  });
  it("artwork failure never prevents reading subject metadata", async () => {
    const service = new CatalogService({ artworkMap: null, tmdb: new TmdbConfig(token), transport: transport(url => {
      if (url.origin === "https://api.bgm.tv") return subject;
      throw new Error("network unavailable");
    }) });
    expect((await service.artwork(42)).state).toBe("unavailable");
    expect((await service.subject(42)).id).toBe(42);
  });
  it("accepts real nullable calendar pictures and keeps malformed upstream data retryable", async () => {
    const nullable = new CatalogService({ artworkMap: null, transport: transport(() => [{ weekday: { id: 1 }, items: [{ ...subject, images: null }] }]) });
    expect((await nullable.calendar())[0]?.items[0]?.images).toBeNull();
    let broken = true;
    const recovery = new CatalogService({ artworkMap: null, transport: transport(() => broken ? { id: "invalid" } : subject) });
    await expect(recovery.subject(42)).rejects.toMatchObject({ statusCode: 502, retryable: true });
    broken = false;
    expect((await recovery.subject(42)).id).toBe(42);
  });
  it("rejects private-image path injection before issuing any request", async () => {
    const service = new CatalogService({ artworkMap: null, transport: transport(() => { throw new Error("must never fetch"); }) });
    await expect(service.image("http://127.0.0.1/private.jpg")).rejects.toThrow("图片路径无效");
    await expect(service.image("..%2fprivate.jpg")).rejects.toThrow("图片路径无效");
  });
  it("exposes validated read routes and preserves upstream failures as 502", async () => {
    const service = new CatalogService({ artworkMap: null, transport: transport(url => {
      if (url.pathname === "/calendar") return [{ weekday: { id: 1 }, items: [subject] }];
      if (url.pathname === "/v0/episodes") return { total: 201, data: [{ id: 1001, sort: 101, name: "章节" }] };
      return ["/v0/subjects", "/v0/search/subjects"].includes(url.pathname) ? { total: 1, data: [subject] } : subject;
    }) });
    const app = createApp({ config: testConfig(), catalog: service, readiness: { async check() { throw new Error("not used"); } } });
    try {
      const home = await app.inject({ method: "GET", url: "/v1/home" });
      expect(home.statusCode).toBe(200); expect(home.json().picks.data[0].id).toBe(42);
      expect((await app.inject({ method: "GET", url: "/v1/subjects/42/episodes?offset=100" })).json().total).toBe(201);
      expect((await app.inject({ method: "GET", url: "/v1/subjects/-1" })).statusCode).toBe(400);
      expect((await app.inject({ method: "POST", url: "/v1/search", payload: { keyword: "" } })).statusCode).toBe(400);
      expect((await app.inject({ method: "GET", url: "/v1/subjects/42/artwork" })).json().state).toBe("notConfigured");
    } finally { await app.close(); }
  });
});
