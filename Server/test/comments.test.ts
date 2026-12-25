import { describe, expect, it } from "vitest";
import { CatalogService } from "../src/metadata/catalog.js";
import { TmdbConfig } from "../src/config/config.js";
import { createApp } from "../src/api/app.js";
import { testConfig } from "./helpers/test-config.js";
import type { FetchTransport } from "../src/providers/types.js";

describe("public Bangumi short reviews", () => {
  it("preserves total and pagination, strips unused user data, caches pages and sends no credentials", async () => {
    const calls: string[] = [];
    const transport: FetchTransport = {
      async fetch(url, options) {
        const parsed = new URL(url); calls.push(parsed.search);
        expect(parsed.origin).toBe("https://next.bgm.tv");
        expect(parsed.pathname).toBe("/p1/subjects/42/comments");
        expect(parsed.searchParams.get("limit")).toBe("20");
        expect(options.headers?.Authorization).toBeUndefined();
        expect(options.headers?.Cookie).toBeUndefined();
        expect(options.maxRedirects).toBe(0);
        return { finalUrl: parsed, response: new Response(JSON.stringify({ total: 45, data: [
          { id: 101, user: { username: "self-made", nickname: "自造观众", sign: "unused", joinedAt: 0, avatar: { medium: "https://lain.bgm.tv/a.jpg" } }, rate: 8, comment: "自造短评", updatedAt: 1790000000 }
        ] })) };
      }, async readText(response) { return response.text(); }
    };
    const service = new CatalogService({ transport, artworkMap: null, tmdb: new TmdbConfig("self-made-test-credential-never-real") });
    const app = createApp({ config: testConfig(), catalog: service, readiness: { async check() { throw new Error("unused"); } } });
    try {
      for (const offset of [0,20,20]) {
        const response = await app.inject({ method: "GET", url: `/v1/subjects/42/comments?offset=${offset}` });
        expect(response.statusCode).toBe(200);
        expect(response.json().total).toBe(45);
        expect(response.json().data[0].user.sign).toBeUndefined();
        expect(response.json().data[0].updatedAt).toBe(1790000000);
      }
      expect(calls).toEqual(["?limit=20&offset=0", "?limit=20&offset=20"]);
      for (const path of ["/v1/subjects/-1/comments", "/v1/subjects/42/comments?offset=-1", "/v1/subjects/42/comments?offset=10001"]) {
        expect((await app.inject({ method: "GET", url: path })).statusCode).toBe(400);
      }
    } finally { await app.close(); }
  });
  it("does not cache a failed response as an empty success and retries the same page", async () => {
    let count = 0;
    const transport: FetchTransport = {
      async fetch(url) {
        if (++count === 1) throw new Error("offline");
        return { finalUrl: new URL(url), response: new Response('{"total":0,"data":[]}') };
      }, async readText(response) { return response.text(); }
    };
    const service = new CatalogService({ transport, artworkMap: null });
    await expect(service.comments(42, 20)).rejects.toThrow();
    expect(await service.comments(42, 20)).toEqual({ total: 0, data: [] });
    expect(count).toBe(2);
  });
});
