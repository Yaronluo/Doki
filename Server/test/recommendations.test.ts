import { describe, expect, it } from "vitest";
import { CatalogService } from "../src/metadata/catalog.js";
import { createApp } from "../src/api/app.js";
import { testConfig } from "./helpers/test-config.js";
import type { FetchTransport } from "../src/providers/types.js";

describe("anonymous subject recommendations", () => {
  it("keeps upstream order and total, uses fixed windows, caches pages without sending credentials", async () => {
    const calls: string[] = [];
    const transport: FetchTransport = {
      async fetch(url, options) {
        const parsed = new URL(url); calls.push(parsed.search);
        expect(parsed.origin).toBe("https://next.bgm.tv");
        expect(parsed.pathname).toBe("/p1/subjects/42/recs");
        expect(parsed.searchParams.get("limit")).toBe("10");
        expect(options.headers?.Authorization).toBeUndefined();
        expect(options.headers?.Cookie).toBeUndefined();
        expect(options.maxRedirects).toBe(0);
        return { finalUrl: parsed, response: new Response(JSON.stringify({ total: 25, data: [
          { subject: { id: 99, name: "self-made", nameCN: "自造推荐", type: 2, nsfw: false }, sim: 0.5, count: 2 }
        ] })) };
      }, async readText(response) { return response.text(); }
    };
    const service = new CatalogService({ transport, artworkMap: null });
    const app = createApp({ config: testConfig(), catalog: service, readiness: { async check() { throw new Error("unused"); } } });
    try {
      for (const offset of [0,10,10]) {
        const response = await app.inject({ method: "GET", url: `/v1/subjects/42/recommendations?offset=${offset}` });
        expect(response.statusCode).toBe(200);
        expect(response.json()).toEqual({ total: 25, data: [{ subject: { id: 99, name: "self-made", nameCN: "自造推荐", type: 2, nsfw: false } }] });
      }
      expect(calls).toEqual(["?limit=10&offset=0", "?limit=10&offset=10"]);
      for (const path of ["/v1/subjects/0/recommendations", "/v1/subjects/42/recommendations?offset=-1", "/v1/subjects/42/recommendations?offset=10001"]) {
        expect((await app.inject({ method: "GET", url: path })).statusCode).toBe(400);
      }
    } finally { await app.close(); }
  });
  it("retries failure at the original offset", async () => {
    let count = 0;
    const transport: FetchTransport = {
      async fetch(url) {
        if (++count === 1) throw new Error("offline");
        return { finalUrl: new URL(url), response: new Response('{"total":0,"data":[]}') };
      }, async readText(response) { return response.text(); }
    };
    const service = new CatalogService({ transport, artworkMap: null });
    await expect(service.recommendations(42, 10)).rejects.toThrow();
    expect(await service.recommendations(42, 10)).toEqual({ total: 0, data: [] });
    expect(count).toBe(2);
  });
});
