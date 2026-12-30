import { get as load, set as save } from "idb-keyval";
import preset from "../../../shared/channels.json";
import { type Item, isWatched } from "../plex/types.ts";
import { type Credentials, fetchEntries, type ListEntry, locate, radarrEntries, tmdbProvider } from "./lists.ts";
import { LibraryIndex } from "./matching.ts";

export type Source =
  | { type: "list"; url: string }
  | { type: "studio"; names: string[] }
  | { type: "tmdb"; provider: number }
  /** Only the list's id: the address and key live in settings, so a shared channel pack can't point a key at somebody else's server. */
  | { type: "radarr"; listID: number; name: string }
  | { type: "collection"; ratingKey: string; title: string }
  | { type: "file"; name: string; entries: ListEntry[] };
export type Style = "condensed" | "wide" | "rounded";
/** What plays when a channel is opened. */
export const openings = { glow: "Glow", curtain: "Curtain", stardust: "Stardust", iris: "Iris", current: "Current", eclipse: "Eclipse", bounce: "Bounce", leader: "Film leader", watercolour: "Watercolour", rolling: "Rolling letters", rising: "Rising", clip: "Your own clip", none: "None" } as const;
export type Opening = keyof typeof openings;
export interface Channel { id: string; name: string; wordmark: string; style: Style; accent: string; ink: string; blurb: string; sources: Source[]; shelves: { title: string; studios: string[] }[]; opening?: Opening }
/** A channel after its sources have been matched against the library. */
export interface Contents { items: Item[]; ranked: Item[]; missing: ListEntry[]; errors: string[] }

export const presets = preset.channels as Channel[];
/** Channels saved before openings existed get the one their preset has. */
export const openingOf = (c: Channel): Opening => c.opening ?? presets.find((p) => p.id === c.id)?.opening ?? "glow";
export const newChannel = (): Channel => ({ id: `channel-${Date.now().toString(36)}`, name: "", wordmark: "", style: "condensed", accent: "#8AB4FF", ink: "#080B12", blurb: "", sources: [], shelves: [] });

export function sourceLabel(s: Source): string {
  switch (s.type) {
    case "list": return locate(s.url)?.name ?? s.url;
    case "studio": return s.names.length > 2 ? `${s.names.slice(0, 2).join(", ")} and ${s.names.length - 2} more studios` : s.names.join(", ");
    case "tmdb": return "Streaming catalogue from TMDB";
    case "collection": return s.title;
    default: return s.name;
  }
}

/** Reads a channel pack from a file. Unknown sources are dropped, and nothing in it is trusted to be well formed. */
export function readPack(text: string): Channel[] {
  let pack: { channels?: unknown };
  try { pack = JSON.parse(text); } catch { throw new Error("That file isn't a Foyer channel pack."); }
  if (!Array.isArray(pack?.channels)) throw new Error("That file isn't a Foyer channel pack.");
  const str = (v: unknown, or = "") => (typeof v === "string" ? v : or), hex = (v: unknown, or: string) => (/^#[0-9a-f]{6}$/i.test(str(v)) ? str(v) : or), strings = (v: unknown) => (Array.isArray(v) ? v.filter((x) => typeof x === "string") : []);
  const source = (s: any): Source | undefined => {
    switch (s?.type) {
      case "list": return { type: "list", url: str(s.url) };
      case "studio": return { type: "studio", names: strings(s.names) };
      case "tmdb": return Number.isInteger(s.provider) ? { type: "tmdb", provider: s.provider } : undefined;
      case "radarr": return Number.isInteger(s.listID) ? { type: "radarr", listID: s.listID, name: str(s.name, "Radarr list") } : undefined;
      case "collection": return { type: "collection", ratingKey: str(s.ratingKey), title: str(s.title, "Collection") };
      case "file": return Array.isArray(s.entries) ? { type: "file", name: str(s.name, "Imported file"), entries: s.entries } : undefined;
    }
  };
  return pack.channels.filter((c) => str(c?.id) && str(c?.name)).map((c): Channel => ({
    id: str(c.id), name: str(c.name), wordmark: str(c.wordmark, c.name), style: ["condensed", "wide", "rounded"].includes(c.style) ? c.style : "condensed",
    accent: hex(c.accent, "#8AB4FF"), ink: hex(c.ink, "#080B12"), blurb: str(c.blurb), sources: (Array.isArray(c.sources) ? c.sources : []).map(source).filter((s: Source | undefined) => s !== undefined),
    shelves: (Array.isArray(c.shelves) ? c.shelves : []).map((s: any) => ({ title: str(s?.title), studios: strings(s?.studios) })),
    ...(str(c.opening) in openings && { opening: c.opening }),
  }));
}
export const writePack = (channels: Channel[]) => JSON.stringify({ version: 1, channels }, null, 2);

// ---- Fetched lists are kept so channels open instantly and survive a list site being down. ----
interface Record { entries: ListEntry[]; date: number }
const TTL = 6 * 3600_000, inFlight = new Map<string, Promise<ListEntry[]>>();
let expiredAt = 0;
/** Makes the next lookup go to the network while keeping old copies as a fallback. */
export const expireLists = () => { expiredAt = Date.now(); };

async function cached(key: string, fetcher: () => Promise<ListEntry[]>): Promise<ListEntry[]> {
  const running = inFlight.get(key);
  if (running) return running;
  const work = (async () => {
    const old = await load<Record>(`list:${key}`).catch(() => undefined);
    if (old && old.date > expiredAt && Date.now() - old.date < TTL) return old.entries;
    try {
      const entries = await fetcher();
      if (entries.length) await save(`list:${key}`, { entries, date: Date.now() } satisfies Record).catch(() => {});
      return entries;
    } catch (e) { if (old) return old.entries; throw e; }
  })().finally(() => inFlight.delete(key));
  inFlight.set(key, work);
  return work;
}

export async function resolveChannel(channel: Channel, index: LibraryIndex, keys: Credentials, collection: (key: string) => Promise<Item[]>): Promise<Contents> {
  const outcomes = await Promise.all(channel.sources.map(async (s): Promise<{ entries?: ListEntry[]; items?: Item[]; error?: string }> => {
    try {
      switch (s.type) {
        case "studio": return { items: index.studios(s.names) };
        case "file": return { entries: s.entries };
        case "collection": return { items: (await collection(s.ratingKey)).map((i) => index.get(i.ratingKey)).filter((i) => i !== undefined) };
        case "tmdb": return { entries: keys.tmdbKey ? await cached(`tmdb:${s.provider}:${keys.region}`, () => tmdbProvider(s.provider, keys)) : [] };
        case "radarr": return { entries: await cached(`radarr:${s.listID}`, () => radarrEntries(s.listID, keys)) };
        case "list": {
          const at = locate(s.url);
          if (!at) return { error: `“${s.url}” isn't a web address.` };
          return { entries: await cached(at.fetch ?? s.url, () => fetchEntries(at, keys)) };
        }
      }
    } catch (e) { return { error: (e as Error).message }; }
  }));
  const lists = outcomes.filter((o) => o.entries).map((o) => index.match(o.entries!)), ranked = new Set<Item>();
  // Interleave the lists so a film list doesn't bury the series list after it.
  for (let i = 0; i < Math.max(0, ...lists.map((l) => l.length)); i++) for (const list of lists) if (list[i]) ranked.add(list[i]!);
  const missing = new Map(outcomes.flatMap((o) => o.entries ?? []).filter((e) => !index.has(e)).map((e) => [e.imdb ?? `${e.kind}:${e.tmdb ?? e.tvdb ?? e.title}`, e]));
  return { ranked: [...ranked], items: [...new Set([...ranked, ...outcomes.flatMap((o) => o.items ?? [])])], missing: [...missing.values()], errors: outcomes.map((o) => o.error).filter((e) => e !== undefined) };
}

/** Works out a channel's rows. */
export function layout(channel: Channel, { items, ranked }: Contents, deck: Item[]) {
  const score = (i: Item) => i.rating ?? i.audienceRating ?? 0, keys = new Set(items.map((i) => i.ratingKey));
  const films = items.filter((i) => i.type === "movie"), series = items.filter((i) => i.type === "show"), newest = items.toSorted((a, b) => (b.addedAt ?? 0) - (a.addedAt ?? 0));
  const withArt = items.filter((i) => i.art), fresh = withArt.filter((i) => !isWatched(i)).slice(0, 6), index = new LibraryIndex(items);
  const rows: { title: string; items: Item[] }[] = [];
  if (items.length > 12) rows.push({ title: "New in your library", items: newest.slice(0, 20) });
  for (const shelf of channel.shelves) rows.push({ title: shelf.title, items: index.studios(shelf.studios) });
  rows.push({ title: "Series", items: series }, { title: "Films", items: films });
  const acclaimed = items.filter((i) => score(i) >= 8).sort((a, b) => score(b) - score(a));
  if (acclaimed.length >= 5 && acclaimed.length < items.length) rows.push({ title: "Highly rated", items: acclaimed });
  // Genre rows need enough titles to be worth a row, and enough left out to mean something.
  const genres = Map.groupBy(items.flatMap((item) => (item.Genre ?? []).map((g) => ({ tag: g.tag, item }))), (g) => g.tag);
  rows.push(...[...genres].filter(([, g]) => g.length >= 5 && g.length < items.length * 0.75).sort(([a, x], [b, y]) => y.length - x.length || a.localeCompare(b)).slice(0, 6).map(([title, g]) => ({ title, items: g.map((x) => x.item) })));
  return { films, series, newest, featured: fresh.length ? fresh : withArt.slice(0, 3), top: ranked.slice(0, 10), continuing: deck.filter((i) => keys.has(i.grandparentRatingKey ?? i.ratingKey)), rows: rows.filter((r) => r.items.length) };
}
