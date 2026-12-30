import { useQueries, useQuery } from "@tanstack/react-query";
import { get as load, set as save } from "idb-keyval";
import { createContext, type ReactNode, useContext, useMemo } from "react";
import { type Channel, type Contents, resolveChannel } from "../lists/channels.ts";
import { best, type Copy, copiesIn, indexed, type Preference, qualityOf, rank, titleKey } from "../lists/copies.ts";
import { LibraryIndex } from "../lists/matching.ts";
import type { MediaProvider } from "../providers/provider.ts";
import { plexTV } from "../plex/api.ts";
import { type Item, isWatched } from "../plex/types.ts";
import { plexToken, queries, session, useServer } from "./session.ts";
import { settings } from "./settings.ts";
import { report } from "./store.ts";

const PAGE = 500;
/** Every film and series, slimmed to what matching and channel rows need. */
async function fetchAll(server: MediaProvider): Promise<Item[]> {
  if (!server.personal) return [];
  const sections = await server.sections(), all: Item[] = [];
  for (const s of sections) {
    const page = async (start: number) => { const p = await server.items(s.key, s.type === "show" ? "show" : "movie", { sort: "titleSort", includeGuids: 1, excludeElements: "Director,Writer,Role,Country,Producer" }, start, PAGE); return { ...p, items: p.items.map((i) => indexed({ ...i, librarySectionID: s.key }, s.title)) }; };
    const first = await page(0), starts = Array.from({ length: Math.max(0, Math.ceil(first.total / PAGE) - 1) }, (_, i) => (i + 1) * PAGE);
    all.push(...first.items);
    for (let i = 0; i < starts.length; i += 4) all.push(...(await Promise.all(starts.slice(i, i + 4).map(page))).flatMap((p) => p.items));
  }
  return all;
}

const Library = createContext({ index: new LibraryIndex(), version: "", ready: false });
export const useLibrary = () => useContext(Library);
export function LibraryProvider({ children }: { children: ReactNode }) {
  const server = useServer(), { user } = session.use(), key = `library:${server.id}:${user?.uuid}`;
  // Last visit's copy shows at once; the server's copy replaces it when it arrives.
  const stored = useQuery({ queryKey: ["index", key, "stored"], queryFn: async () => (await load<Item[]>(key).catch(() => undefined)) ?? null, staleTime: Infinity });
  const fresh = useQuery({ queryKey: ["index", key], queryFn: async () => { const all = await fetchAll(server); await save(key, all).catch(() => {}); return all; }, staleTime: 15 * 60_000 });
  const { mergeCopies, prefer } = settings.use(), merging = mergeCopies ? prefer : undefined;
  const items = fresh.data ?? stored.data, version = `${fresh.data ? fresh.dataUpdatedAt : 1}${merging ?? ""}`;
  const value = useMemo(() => ({ index: new LibraryIndex(items ?? [], merging), version: items ? version : "", ready: !!items }), [items, version, merging]);
  return <Library.Provider value={value}>{children}</Library.Provider>;
}

function useChannelQuery() {
  const { index, version, ready } = useLibrary(), server = useServer(), keys = settings.use();
  const { traktClientID, tmdbKey, region, radarrURL, radarrKey } = keys;
  return (channel: Channel) => ({
    queryKey: ["channel", server.id, version, channel.sources, traktClientID, tmdbKey, region, radarrURL, radarrKey],
    queryFn: () => resolveChannel(channel, index, keys, (k) => server.personal?.collectionItems(k) ?? Promise.resolve([])), enabled: ready && !!server.personal, staleTime: 6 * 3600_000,
    placeholderData: (old?: Contents) => old,
  });
}
export const useChannel = (channel: Channel) => useQuery(useChannelQuery()(channel));
export function useChannels() { const { channels } = settings.use(), query = useChannelQuery(), found = useQueries({ queries: channels.map(query) }); return channels.map((channel, i) => ({ channel, contents: found[i]?.data, loading: !found[i]?.data })); }

// ---- Shared queries ----
export const useSections = () => { const s = useServer(); return useQuery({ queryKey: ["sections", s.id], queryFn: () => s.sections(), staleTime: Infinity }).data ?? []; };
const useDeckQuery = () => { const s = useServer(); return useQuery({ queryKey: ["deck", s.id], queryFn: () => s.continueWatching() }).data; };
export function useDeck() { const row = useDeckQuery(), { index } = useLibrary(); return useMemo(() => index.unique(row ?? []), [row, index]); }
export const useWatchlist = () => { const { user } = session.use(); return useQuery({ queryKey: ["watchlist", user?.uuid], queryFn: () => plexTV.watchlist(plexToken()), enabled: !!plexToken() }); };
/** Watchlist entries come from plex.tv; these are the same titles on this server. */
export function useOwned(items: Item[] = []) {
  const { index } = useLibrary();
  return useMemo(() => {
    const byGuid = new Map(index.items.map((i) => [i.guid, i]));
    const id = (i: Item, source: string) => i.Guid?.find((g) => g.id.startsWith(`${source}://`))?.id.split("://")[1];
    return items.map((item) => ({ item, owned: byGuid.get(item.guid) ?? index.match([{ imdb: id(item, "imdb"), tmdb: Number(id(item, "tmdb")) || undefined, kind: item.type === "show" ? "show" : "movie" }])[0] }));
  }, [index, items]);
}

// ---- Copies ----
/** What a poster's banner says: the best copy owned, or the item's own when copies are listed apart. */
export function useQuality(item: Item) {
  const { index } = useLibrary(), known = index.quality(item), own = best((item.Media ?? []).map((m) => qualityOf(m, item.librarySectionTitle)));
  return index.merging ? best([known, own]) : (own ?? known);
}
/** Every file of a film or episode, in every library, the one to play first at the front. */
export async function findCopies(server: MediaProvider, index: LibraryIndex, item: Item): Promise<Copy[]> {
  const guid = titleKey(item), prefer: Preference = settings.get().prefer;
  let keys = [item.ratingKey];
  // Copies listed apart are chosen by hand, so stay with this one.
  if (server.personal && index.merging && guid?.startsWith("plex://") && (item.type === "movie" || item.type === "episode")) {
    const series = item.grandparentRatingKey ? index.get(item.grandparentRatingKey) : undefined;
    if (item.type === "movie" && index.get(item.ratingKey)) keys = index.copies(item).map((c) => c.ratingKey);
    // Episodes aren't indexed. Only series with several copies are worth asking about.
    else if (item.type === "movie" || !series || index.copies(series).length > 1) keys = await server.personal.sameTitle(guid, item.type).then((all) => all.map((i) => i.ratingKey), () => keys);
    if (!keys.includes(item.ratingKey)) keys.unshift(item.ratingKey);
  }
  const all = keys.length > 1 && server.personal ? await server.personal.details(keys).catch(() => []) : [];
  return rank((all.length ? all : [item.Media?.[0]?.Part?.[0]?.Stream ? item : await server.item(item.ratingKey)]).flatMap(copiesIn), prefer, (c) => c.quality);
}
export function useCopies(item: Item, enabled = true) {
  const server = useServer(), { index, version } = useLibrary();
  return useQuery({ queryKey: ["copies", server.id, item.ratingKey, version], queryFn: () => findCopies(server, index, item), enabled: enabled && (item.type === "movie" || item.type === "episode") });
}

// ---- Actions ----
/** Watch state shows up on most screens, so refetch everything but the slow, rarely changing parts. */
export const refresh = () => queries.invalidateQueries({ predicate: (q) => !["index", "channel", "sections", "watchlist", "filters", "copies", "introdb"].includes(String(q.queryKey[0])) });
export async function toggleWatched(server: MediaProvider, item: Item) { try { await server.personal?.setWatched(!isWatched(item), item.ratingKey); await refresh(); } catch (e) { report(e); } }
export async function removeFromDeck(server: MediaProvider, item: Item) { try { await server.personal?.removeFromContinueWatching(item.ratingKey); await refresh(); } catch (e) { report(e); } }
export async function setWatchlisted(on: boolean, item: Item) { try { await plexTV.setWatchlisted(on, item.guid ?? "", plexToken()); await queries.invalidateQueries({ queryKey: ["watchlist"] }); } catch (e) { report(e); } }
/** The thing to play when someone presses Play on a film, episode, season or series. */
export async function playable(server: MediaProvider, item: Item): Promise<Item | undefined> {
  if (item.type === "movie" || item.type === "episode" || item.type === "clip") return item;
  if (item.type === "collection" || item.type === "playlist") return server.personal && (await (item.type === "playlist" ? server.personal.playlistItems(item.ratingKey) : server.personal.collectionItems(item.ratingKey)))[0];
  if (item.type === "season") { const all = await server.children(item.ratingKey); return all.find((e) => e.viewOffset) ?? all.find((e) => !e.viewCount) ?? all[0]; }
  const deck = [(await server.item(item.ratingKey)).OnDeck?.Metadata ?? []].flat()[0];
  if (deck) return deck;
  // Fully watched: start again from the first proper season.
  const seasons = await server.children(item.ratingKey), season = seasons.find((s) => (s.index ?? 0) > 0) ?? seasons[0];
  return season && (await server.children(season.ratingKey))[0];
}
