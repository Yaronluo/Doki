import { z } from "zod";

// These public read contracts intentionally contain no collection/account state.
export const catalogSubjectSchema = z.object({
  id: z.number().int().positive(), type: z.number().int().nullish(),
  name: z.string(), name_cn: z.string().nullish(), summary: z.string().nullish(),
  date: z.string().nullish(), air_date: z.string().nullish(), platform: z.string().nullish(),
  eps: z.number().nullish(), total_episodes: z.number().nullish(), nsfw: z.boolean().nullish(),
  images: z.object({ large: z.string().nullish(), common: z.string().nullish(), medium: z.string().nullish() }).nullish(),
  rating: z.object({ score: z.number().nullish(), rank: z.number().nullish(), total: z.number().nullish(), count: z.record(z.string(), z.number()).nullish() }).nullish(),
  collection: z.object({ doing: z.number().nullish(), wish: z.number().nullish(), collect: z.number().nullish() }).nullish(),
  tags: z.array(z.object({ name: z.string(), count: z.number().nullish() })).nullish()
});
export const catalogPageSchema = z.object({ total: z.number(), limit: z.number().nullish(), offset: z.number().nullish(), data: z.array(catalogSubjectSchema) });
export const calendarSchema = z.array(z.object({ weekday: z.object({ id: z.number().int().min(1).max(7) }), items: z.array(catalogSubjectSchema) }));
export const catalogEpisodeSchema = z.object({ id: z.number().int().positive(), type: z.number().nullish(), sort: z.number(), ep: z.number().nullish(), name: z.string(), name_cn: z.string().nullish(), desc: z.string().nullish(), airdate: z.string().nullish(), duration: z.string().nullish() });
export const episodePageSchema = z.object({ total: z.number(), limit: z.number().nullish(), offset: z.number().nullish(), data: z.array(catalogEpisodeSchema) });
export const catalogSearchSchema = z.object({ keyword: z.string().trim().min(1).max(100), offset: z.number().int().min(0).max(10000).default(0) });
export const artworkCandidateSchema = z.object({ id: z.number().int().positive(), mediaType: z.enum(["tv", "movie", "collection"]), title: z.string(), originalTitle: z.string(), year: z.string(), backdropURL: z.string().nullable(), exactMatch: z.boolean() });
export const artworkResponseSchema = z.object({ state: z.enum(["ready", "notConfigured", "unavailable", "noMatch"]), candidates: z.array(artworkCandidateSchema), selected: artworkCandidateSchema.nullable() });
export const episodeArtworkSchema = z.object({
  state: z.enum(["ready", "notConfigured", "unavailable", "noMatch"]),
  data: z.array(z.object({ bgmEpisodeId: z.number().int().positive(), stillURL: z.string().regex(/^\/v1\/artwork\/tmdb-still\/[A-Za-z0-9_-]+\.(jpg|png|webp)$/) })).max(1000)
});
export const creditSchema = z.object({
  id: z.number().int().positive(), name: z.string(), type: z.number().int().nullish(), relation: z.string().nullish(),
  // Character cast rows carry the subject they belong to; this is what lets the
  // clients separate anime/game voice roles from live-action actors.
  staff: z.string().nullish(), subject_id: z.number().int().positive().nullish(), subject_name: z.string().nullish(),
  subject_name_cn: z.string().nullish(), subject_type: z.number().int().nullish(),
  images: z.object({ large: z.string().nullish(), medium: z.string().nullish(), small: z.string().nullish() }).nullable().nullish(),
  actors: z.array(z.object({ id: z.number(), name: z.string() })).nullish()
});
export const creditsSchema = z.array(creditSchema);
export const recommendationPageSchema = z.object({ total: z.number().int().nonnegative(), data: z.array(z.object({
  subject: z.object({ id: z.number().int().positive(), type: z.number().int(), name: z.string(), nameCN: z.string().nullish(), nsfw: z.boolean().nullish(),
    images: catalogSubjectSchema.shape.images, rating: z.object({ score: z.number().nullish(), rank: z.number().nullish(), total: z.number().nullish() }).nullish()
  })
})).max(10) });
export const commentPageSchema = z.object({
  total: z.number().int().nonnegative(),
  data: z.array(z.object({
    id: z.number().int().positive(),
    user: z.object({ username: z.string(), nickname: z.string(), avatar: z.object({ small: z.string().nullish(), medium: z.string().nullish(), large: z.string().nullish() }).nullish() }),
    rate: z.number().int(), comment: z.string().max(20000), updatedAt: z.number().int().nonnegative()
  })).max(100)
});

// Bounded, anonymous editorial queries. Fixed origin and no arbitrary upstream URL.
const comparisons = z.array(z.string().regex(/^(>=|<=|>|<)[0-9.\-]+$/).max(24)).max(3);
export const discoveryQuerySchema = z.object({
  keyword: z.literal(""), sort: z.enum(["heat", "score", "rank"]),
  filter: z.object({ type: z.tuple([z.literal(2)]), nsfw: z.literal(false),
    air_date: comparisons.optional(), rating: comparisons.optional(), rating_count: comparisons.optional(),
    tag: z.array(z.string().trim().min(1).max(30)).max(1).optional()
  }).strict()
}).strict();
export const catalogRelationsSchema = z.array(z.object({ id: z.number().int().positive(), type: z.number().nullish(), relation: z.string(), name: z.string(), name_cn: z.string().nullish() }));

export const catalogBrowseSchema = z.object({
  sort: z.enum(["rank", "date"]).default("rank"), year: z.coerce.number().int().min(1).max(9999).optional(),
  offset: z.coerce.number().int().min(0).max(9999).default(0), limit: z.coerce.number().int().min(1).max(100).default(24)
}).strict();
export const catalogBrowsePageSchema = catalogPageSchema.extend({
  sourceIDs: z.array(z.number().int().positive()).max(100), sourceYear: z.number().int().min(1).max(9999).nullable()
});

export const discoveryPaginationSchema = z.object({
  offset: z.coerce.number().int().min(0).max(999).default(0),
  limit: z.coerce.number().int().min(1).max(80).default(80)
}).strict();
export const discoveryPageSchema = catalogPageSchema.extend({ sourceIDs: z.array(z.number().int().positive()).max(80) });

export const personDetailSchema = z.object({ id: z.number().int().positive(), name: z.string(), summary: z.string().max(100000), images: creditSchema.shape.images });
export const personWorksSchema = z.array(z.object({ id: z.number().int().positive(), type: z.number().int(), name: z.string(), name_cn: z.string().nullish(), image: z.string().nullish(), staff: z.string().nullish() })).max(20000);
