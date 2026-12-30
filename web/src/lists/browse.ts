import { clearLogo, type Item } from "../plex/types.ts";
import type { LibraryIndex } from "./matching.ts";

// The rows on a library's Browse tab, worked out from the saved index so they show without asking the server.
// Mirrors the Mac app's Browse.swift; both are checked against shared/fixtures/browse.json.

export interface BrowseRow {
  id: string; title: string;
  /** What the row shows. Some rows pick differently each day. */
  items: Item[];
  /** What "See all" shows, best first. */
  all: Item[];
}
const SHOWN = 30, POOL = 150, MOST = 300, FEWEST = 6;
const compare = (a: string | number, b: string | number) => (a < b ? -1 : a > b ? 1 : 0);

/** `day` is any number that changes daily. */
export function browseRows(items: Item[], day: number): BrowseRow[] {
  const ranked = items.map((item) => ({ item, score: standing(item) })).sort((a, b) => b.score - a.score || compare(a.item.ratingKey, b.item.ratingKey));
  const rows: BrowseRow[] = [], used = new Set<string>();
  const add = (id: string, title: string, belongs: (item: Item, score: number) => boolean, varies = true) => {
    const all = ranked.filter((r) => belongs(r.item, r.score)).map((r) => r.item);
    // A row needs enough titles to be worth having, and enough left out to mean something.
    if (all.length < FEWEST || all.length * 4 > items.length * 3) return;
    let picks = all.slice(0, POOL);
    const fresh = picks.filter((i) => !used.has(i.ratingKey));
    if (fresh.length >= FEWEST) picks = fresh;
    if (varies) picks = picks.map((item) => ({ item, at: shuffle(item, day) })).sort((a, b) => a.at - b.at || compare(a.item.ratingKey, b.item.ratingKey)).map((p) => p.item);
    picks = picks.slice(0, SHOWN);
    // Only the ones in view without scrolling count as seen.
    for (const i of picks.slice(0, 10)) used.add(i.ratingKey);
    rows.push({ id, title, items: picks, all: all.slice(0, MOST) });
  };

  const famous = new Set(ranked.slice(0, Math.min(100, Math.floor(items.length / 4))).map((r) => r.item.ratingKey));
  add("gems", "Unwatched hidden gems", (i, score) => score >= 7 && !i.viewCount && !i.viewOffset && !i.viewedLeafCount && !famous.has(i.ratingKey));
  add("top", "Highest rated", (_, score) => score >= 7.5, false);
  add("hdr", "Best in 4K HDR and Dolby Vision", (i) => !!i.quality && i.quality.lines >= 2160 && i.quality.range > 0, false);
  add("short", "Under 100 minutes", (i) => i.type === "movie" && (i.duration ?? 0) >= 40 * 60_000 && (i.duration ?? 0) < 100 * 60_000);

  const common = (values: (i: Item) => string[], count: number) => {
    const seen = new Map<string, number>();
    for (const i of items) for (const v of new Set(values(i))) seen.set(v, (seen.get(v) ?? 0) + 1);
    return [...seen].filter(([, n]) => n >= FEWEST && n * 4 <= items.length * 3).sort(([a, x], [b, y]) => y - x || compare(a, b)).slice(0, count).map(([v]) => v);
  };
  const decade = (i: Item) => (i.year && i.year >= 1900 ? String(Math.floor(i.year / 10) * 10) : undefined);
  const genres = common((i) => (i.Genre ?? []).map((g) => g.tag).filter((t) => t !== "Short" && t !== "TV Movie"), 6), studios = common((i) => (i.studio ? [i.studio] : []), 4);
  const decades = common((i) => { const d = decade(i); return d ? [d] : []; }, 6).sort().reverse();
  // Mixed together, so it isn't six genres in a row.
  for (let n = 0; n < 6; n++) {
    const g = genres[n], d = decades[n], s = studios[n];
    if (g) add(`genre:${g}`, g, (i) => !!i.Genre?.some((x) => x.tag === g));
    if (d) add(`decade:${d}`, `The ${d}s`, (i) => decade(i) === d);
    if (s) add(`studio:${s}`, `From ${s}`, (i) => i.studio === s);
  }
  return rows;
}

/** How highly to rank a title. Servers don't say how many people voted, so a lone high score is weak
 *  evidence: a film scored 10 by three people would top every row. Two scores that agree are better,
 *  and series, which only ever have one, count for more when Plex holds artwork and several episodes. */
export function standing(i: Item): number {
  if (i.rating != null && i.audienceRating != null) return Math.min(i.rating, i.audienceRating);
  const only = i.audienceRating ?? i.rating;
  if (only == null || only >= 9.8) return 0;
  return i.type === "show" && clearLogo(i) && (i.leafCount ?? 0) >= 5 ? only : Math.max(0, only - 1.5);
}

/** FNV-1a: the same order all day, a different one tomorrow, and the same as on the Mac. */
function shuffle(i: Item, day: number) {
  let h = 2_166_136_261;
  for (const c of `${day}:${i.ratingKey}`) h = Math.imul(h ^ c.charCodeAt(0), 16_777_619);
  return h >>> 0;
}

/** One library's titles, each as the copy that's in that library. */
export function inSection(index: LibraryIndex, key: string): Item[] {
  const here = (i: Item) => String(i.librarySectionID) === key;
  return index.merging ? index.items.flatMap((i) => index.copies(i).find(here) ?? []) : index.items.filter(here);
}
/** Days since 1970 where the viewer is. */
export const today = () => { const now = new Date(); return Math.floor((now.getTime() - now.getTimezoneOffset() * 60_000) / 86_400_000); };
