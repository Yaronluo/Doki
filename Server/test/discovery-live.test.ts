import { expect, it } from "vitest";
import { CatalogService } from "../src/metadata/catalog.js";

it.skipIf(process.env.DOKI_LIVE_DISCOVERY !== "1")("live Hub egress reads quarter candidates and series enrichment", async () => {
  const catalog = new CatalogService({ artworkMap: null });
  const picks = await catalog.picks();
  expect(picks.data.length).toBeGreaterThan(0);
  expect(picks.data.every(s => s.type === 2 && s.nsfw !== true)).toBe(true);
  const page = await catalog.discover({ keyword: "", sort: "score", filter: { type: [2], nsfw: false, rating: [">=7.5"], rating_count: [">=3000"], air_date: ["<2021-11-02"] } });
  const first = page.data[0]!;
  const relations = await catalog.relations(first.id);
  const episodes = await catalog.episodes(first.id, 0);
  expect(relations.length).toBeGreaterThan(0);
  expect(episodes.data.length).toBeGreaterThan(0);
  console.log(`LIVE_HUB_DISCOVERY quarter=${picks.data.length} classics=${page.data.length} subject=${first.id} relations=${relations.length} episodes=${episodes.data.length}`);
}, 60_000);
