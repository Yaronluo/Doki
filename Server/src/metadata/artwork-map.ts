import { SafeFetcher } from "../providers/safe-fetch.js";
import type { FetchTransport } from "../providers/types.js";
export interface MappedArtwork { subjectId: number; mediaType: "tv" | "movie" | "collection"; mediaId: number; backdropPath: string | null; manual: boolean; stillsRef?: string; episodeMapping?: string }
export function parseArtworkMap(text: string): Map<number, MappedArtwork> {
  if (!text.startsWith("# bangumi-tmdb-map v1") || Buffer.byteLength(text) > 16 * 1024 * 1024) throw new Error("Invalid artwork map");
  const result = new Map<number, MappedArtwork>();
  for (const row of text.split("\n")) {
    if (row.startsWith("#")) continue;
    const columns = row.split("\t");
    const subjectId = Number(columns[0]);
    if (columns.length < 5 || !Number.isSafeInteger(subjectId) || subjectId <= 0) continue;
    const ref = /^(tv|movie|collection)\/([1-9][0-9]*)$/.exec(columns[1]!);
    // A stills-only association is valid even without an entire-series backdrop.
    const stillsRef = /^tv\/[1-9][0-9]*(?:\/season\/[0-9]{1,3})?$/.test(columns[3] ?? "") ? columns[3]! : undefined;
    if (!ref && !stillsRef) continue;
    const path = columns[2] ?? "";
    result.set(subjectId, { subjectId, mediaType: (ref?.[1] ?? "tv") as MappedArtwork["mediaType"], mediaId: Number(ref?.[2] ?? stillsRef!.split("/")[1]), backdropPath: ref && /^\/[A-Za-z0-9_-]+\.(jpg|png|webp)$/.test(path) ? path : null, manual: columns[4] === "manual", ...(stillsRef ? { stillsRef } : {}), ...(columns[5] ? { episodeMapping: columns[5] } : {}) });
  }
  if (!result.size) throw new Error("Empty artwork map");
  return result;
}
export class PublicArtworkMap {
  #entries = new Map<number, MappedArtwork>();
  #expires = 0;
  #pending: Promise<void> | undefined;
  constructor(readonly transport: FetchTransport = new SafeFetcher({ timeoutMs: 15000, maxRedirects: 0 })) {}
  async lookup(id: number): Promise<MappedArtwork | undefined> {
    if (Date.now() >= this.#expires) {
      this.#pending ??= this.#refresh().finally(() => { this.#pending = undefined; });
      await this.#pending;
    }
    return this.#entries.get(id);
  }
  async #refresh(): Promise<void> {
    try {
      const { response } = await this.transport.fetch("https://raw.githubusercontent.com/GrahamZen/bangumi-tmdb-map/main/map/bgm-tmdb.tsv", { maxRedirects: 0 });
      if (!response.ok) throw new Error("Map unavailable");
      this.#entries = parseArtworkMap(await this.transport.readText(response, { maxBytes: 16 * 1024 * 1024 }));
      this.#expires = Date.now() + 6 * 3600_000;
    } catch { this.#expires = Date.now() + 60_000; }
  }
}
