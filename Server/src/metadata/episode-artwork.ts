/** Only explicit regular-episode mappings are used. Never guess season 1 or
 * zip two lists: Bangumi often splits seasons and TMDB inserts recap episodes. */
export function mappedEpisode(mapping: string, sort: number): { season: number; episode: number } | null {
  if (!Number.isSafeInteger(sort) || sort < 1 || sort > 10000 || mapping.length > 8000) return null;
  const matches: { season: number; episode: number }[] = [];
  for (const token of mapping.trim().split(/\s+/)) {
    const open = /^S(\d{1,3})E([1-9]\d{0,4})$/.exec(token);
    const range = /^(\d{1,5})(?:-(\d{1,5}))?:S(\d{1,3})E([1-9]\d{0,4})$/.exec(token);
    if (open && sort >= 1) matches.push({ season: Number(open[1]), episode: Number(open[2]) + sort - 1 });
    if (range) {
      const start = Number(range[1]), end = Number(range[2] ?? range[1]);
      if (start >= 1 && sort >= start && sort <= end) matches.push({ season: Number(range[3]), episode: Number(range[4]) + sort - start });
    }
  }
  return matches.length === 1 ? matches[0]! : null;
}
