import { describe, expect, it } from "vitest";
import { mappedEpisode } from "../src/metadata/episode-artwork.js";
import { parseArtworkMap, PublicArtworkMap } from "../src/metadata/artwork-map.js";
import { CatalogService } from "../src/metadata/catalog.js";
import { TmdbConfig } from "../src/config/config.js";
import type { FetchTransport } from "../src/providers/types.js";
import { createApp } from "../src/api/app.js";
import { testConfig } from "./helpers/test-config.js";

describe("mapped episode artwork", () => {
  it("handles split cours, inserted recap offsets and rejects ambiguous/noninteger mappings", () => {
    expect(mappedEpisode("S2E1", 3)).toEqual({ season: 2, episode: 3 });
    expect(mappedEpisode("1-8:S1E1 9-16:S1E10 SP8.5:S1E9", 9)).toEqual({ season: 1, episode: 10 });
    expect(mappedEpisode("13-24:S3E1", 13)).toEqual({ season: 3, episode: 1 });
    for (const [text, sort] of [["",1], ["S2E1",1.5], ["1-4:S1E1",5], ["S1E1 2:S2E1",2], ["1-4:S1E1 3-8:S1E3",3]] as const) {
      expect(mappedEpisode(text, sort)).toBeNull();
    }
  });
  it("keeps stills-only references and never uses the backdrop season as an episode guess", () => {
    const table = "# bangumi-tmdb-map v1\n42\t\t\ttv/90/season/2\tmanual\tS2E1\n43\ttv/91\t/Banner.jpg\t\tauto\t\n";
    const entries = parseArtworkMap(table);
    expect(entries.get(42)).toMatchObject({ stillsRef: "tv/90/season/2", episodeMapping: "S2E1", backdropPath: null });
    expect(entries.get(43)?.stillsRef).toBeUndefined();
  });
  it("does not contact any upstream when TMDB is not configured", async () => {
    const t: FetchTransport = { async fetch() { throw new Error("must not fetch"); }, async readText(r) { return r.text(); } };
    expect(await new CatalogService({ transport: t }).episodeArtwork(42)).toEqual({ state: "notConfigured", data: [] });
  });
  it("maps stable Bangumi IDs, paginates and filters missing or poisoned stills without leaking credentials", async () => {
    const calls: string[] = [];
    const t: FetchTransport = {
      async fetch(raw, options) {
        const url = new URL(raw); calls.push(url.pathname + url.search);
        let data: unknown;
        if (url.hostname === "raw.githubusercontent.com") {
          expect(options.headers?.Authorization).toBeUndefined();
          return { response: new Response("# bangumi-tmdb-map v1\n42\ttv/90\t/Hero.jpg\ttv/90\tauto\t1:S2E1 2-4:S2E3\n"), finalUrl: url };
        }
        if (url.hostname === "api.bgm.tv") {
          expect(options.headers?.Authorization).toBeUndefined();
          data = url.searchParams.get("offset") === "0"
            ? { total: 4, data: [{ id: 801, sort: 1, name: "One" }, { id: 802, sort: 2, name: "Two" }] }
            : { total: 4, data: [{ id: 803, sort: 3, name: "Three" }, { id: 804, sort: 4, name: "Four" }] };
        } else {
          expect(url.origin).toBe("https://api.themoviedb.org");
          expect(url.pathname).toBe("/3/tv/90/season/2");
          expect(options.headers?.Authorization).toBe("Bearer self-made-test-token-not-a-real-credential");
          expect(options.maxRedirects).toBe(0);
          data = { episodes: [
            { episode_number: 1, season_number: 2, still_path: "/One.jpg" },
            { episode_number: 2, season_number: 2, still_path: "/Recap.jpg" },
            { episode_number: 3, season_number: 2, still_path: "/Two.jpg" },
            { episode_number: 4, season_number: 2, still_path: null },
            { episode_number: 5, season_number: 2, still_path: "//private.invalid/a.jpg" }
          ] };
        }
        return { response: new Response(JSON.stringify(data)), finalUrl: url };
      }, async readText(r) { return r.text(); }
    };
    const service = new CatalogService({ transport: t, artworkMap: new PublicArtworkMap(t), tmdb: new TmdbConfig("self-made-test-token-not-a-real-credential") });
    const app = createApp({ config: testConfig(), catalog: service, readiness: { async check() { throw new Error("unused"); } } });
    try {
      const reply = await app.inject({ method: "GET", url: "/v1/subjects/42/episode-artwork" });
      expect(reply.statusCode).toBe(200);
      expect(reply.json()).toEqual({ state: "ready", data: [
        { bgmEpisodeId: 801, stillURL: "/v1/artwork/tmdb-still/One.jpg" },
        { bgmEpisodeId: 802, stillURL: "/v1/artwork/tmdb-still/Two.jpg" }
      ] });
      expect(await service.episodeArtwork(42)).toEqual(reply.json());
      expect(calls.filter(c => c.startsWith("/3/"))).toHaveLength(1);
      expect(calls.filter(c => c.startsWith("/v0/episodes"))).toHaveLength(2);
    } finally { await app.close(); }
  });
  it("fetches still bytes at w780 from the fixed image origin with no bearer", async () => {
    const t: FetchTransport = {
      async fetch(url, options) {
        expect(url).toBe("https://image.tmdb.org/t/p/w780/Still.jpg");
        expect(options.headers?.Authorization).toBeUndefined();
        expect(options.maxRedirects).toBe(0);
        return { response: new Response(new Uint8Array([1,2,3]), { headers: { "content-type": "image/jpeg" } }), finalUrl: new URL(url) };
      }, async readText(r) { return r.text(); }
    };
    const service = new CatalogService({ transport: t });
    expect((await service.image("Still.jpg", "w780")).bytes.length).toBe(3);
    await expect(service.image("../secret.jpg", "w780")).rejects.toThrow();
  });
});
