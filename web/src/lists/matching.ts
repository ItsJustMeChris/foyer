import type { Item } from "../plex/types.ts";
import { best, type Preference, type Quality, rank, titleKey, unknown } from "./copies.ts";
import type { ListEntry } from "./lists.ts";

const split = (guid: string) => { const i = guid.indexOf("://"); return i < 0 ? undefined : ([guid.slice(0, i), guid.slice(i + 3)] as const); };
export const normalise = (text: string) => text.normalize("NFKD").toLowerCase().replaceAll("&", "and").replace(/[^\p{L}\p{N}]/gu, "");
const add = (map: Map<string, number[]>, key: string, i: number) => { const list = map.get(key); list ? list.push(i) : map.set(key, [i]); };

/**
 * Looks up library items by external id, title and studio.
 *
 * Libraries often hold several copies of a title: 1080p here, 4K there. Given a preference, the index
 * lists each title once, and any copy's key leads to that one entry.
 */
export class LibraryIndex {
  readonly items: Item[];
  private byID = new Map<string, number[]>();
  private byTitle = new Map<string, number[]>();
  private byStudio = new Map<string, number[]>();
  private byKey = new Map<string, Item>();
  /** Copies of each title that has more than one, most wanted first. */
  private byCopy = new Map<string, Item[]>();

  constructor(source: Item[] = [], readonly merging?: Preference) {
    const groups = new Map<string, Item[]>();
    for (const item of source) { const key = titleKey(item); if (key) { const g = groups.get(key); g ? g.push(item) : groups.set(key, [item]); } }
    // Copies of a series can hold different episodes. The fullest one stands for them all.
    for (const [key, g] of groups) if (g.length > 1) this.byCopy.set(key, g[0]!.type === "show" ? g.toSorted((a, b) => (b.leafCount ?? 0) - (a.leafCount ?? 0) || (a.ratingKey < b.ratingKey ? -1 : 1)) : rank(g, merging ?? "best", (i) => i.quality ?? unknown));
    const seen = new Set<string>();
    this.items = !merging ? source : source.flatMap((item) => {
      const key = titleKey(item), copies = key && this.byCopy.get(key);
      if (!key || !copies) return [item];
      if (seen.has(key)) return [];
      seen.add(key);
      // The newest copy decides when the title was added.
      return [{ ...copies[0]!, addedAt: Math.max(...copies.map((c) => c.addedAt ?? 0)) || undefined }];
    });
    this.items.forEach((item, i) => {
      this.byKey.set(item.ratingKey, item);
      const key = merging && titleKey(item);
      if (key) for (const copy of this.byCopy.get(key) ?? []) this.byKey.set(copy.ratingKey, item);
      for (const { id: guid } of item.Guid ?? []) {
        const [source, id] = split(guid) ?? [];
        // IMDb ids are unique across films and series. TMDB and TVDB number them separately.
        if (source) add(this.byID, source === "imdb" ? `imdb:${id}` : `${source}:${item.type}:${id}`, i);
      }
      for (const title of new Set([item.title, item.originalTitle ?? item.title].map(normalise))) if (title) add(this.byTitle, `${item.type}:${title}`, i);
      if (item.studio) add(this.byStudio, normalise(item.studio), i);
    });
  }

  get(ratingKey: string) { return this.byKey.get(ratingKey); }

  /** Every copy of the title, most wanted first. Just the item itself when there's only one. */
  copies(item: Item): Item[] { const key = titleKey(item); return (key && this.byCopy.get(key)) || [this.get(item.ratingKey) ?? item]; }
  /** Drops repeats of a title from a row. A series is replaced by its fullest copy. */
  unique(row: Item[]): Item[] {
    if (!this.merging) return row;
    const seen = new Set<string>();
    return row.flatMap((item) => { const key = titleKey(item) ?? item.ratingKey; if (seen.has(key)) return []; seen.add(key); return [item.type === "show" ? this.copies(item)[0]! : item]; });
  }
  /** The best copy owned, or the item's own quality when copies are listed apart. */
  quality(item: Item): Quality | undefined {
    const copies = this.copies(item);
    return this.merging ? best(copies.map((c) => c.quality)) : (copies.find((c) => c.ratingKey === item.ratingKey) ?? this.get(item.ratingKey))?.quality;
  }

  /** Library items on the list, in list order, each once. */
  match(entries: ListEntry[]): Item[] { return [...new Set(entries.flatMap((e) => this.find(e)))].map((i) => this.items[i]!); }
  has(entry: ListEntry) { return this.find(entry).length > 0; }

  private find(entry: ListEntry): number[] {
    const direct = entry.imdb && this.byID.get(`imdb:${entry.imdb}`);
    if (direct) return direct;
    for (const [source, id] of [["tmdb", entry.tmdb], ["tvdb", entry.tvdb]] as const) {
      if (!id) continue;
      if (entry.kind) { const hit = this.byID.get(`${source}:${entry.kind}:${id}`); if (hit) return hit; }
      else {
        const movie = this.byID.get(`${source}:movie:${id}`), show = this.byID.get(`${source}:show:${id}`);
        if (!movie !== !show) return (movie ?? show)!;
      }
    }
    // Title and year is a last resort. A year is required, and an item that carries ids of its own
    // that disagree with the entry's is a different title with the same name.
    const { title, year } = entry;
    if (!title || !year) return [];
    for (const kind of entry.kind ? [entry.kind] : ["movie", "show"]) {
      const hits = (this.byTitle.get(`${kind}:${normalise(title)}`) ?? []).filter((i) => {
        const item = this.items[i]!;
        return item.year != null && Math.abs(item.year - year) <= 1 && !conflicts(item, entry);
      });
      if (hits.length) return hits;
    }
    return [];
  }

  /** Exact studio names, ignoring case and punctuation, in library order. */
  studios(names: string[]): Item[] { return [...new Set(names.map(normalise))].flatMap((n) => this.byStudio.get(n) ?? []).sort((a, b) => a - b).map((i) => this.items[i]!); }
}

function conflicts(item: Item, entry: ListEntry) {
  return (item.Guid ?? []).some(({ id: guid }) => {
    const [source, id] = split(guid) ?? [], theirs = source === "imdb" ? entry.imdb : source === "tmdb" ? entry.tmdb : source === "tvdb" ? entry.tvdb : undefined;
    return theirs !== undefined && String(theirs) !== id;
  });
}
