import { keepPreviousData, skipToken, useQuery } from "@tanstack/react-query";
import { Link, useLocation, useParams, useSearchParams } from "react-router";
import type { Item } from "../plex/types.ts";
import { setWatchlisted, useLibrary, useOwned, useSections, useWatchlist } from "../state/library.tsx";
import { useServer } from "../state/session.ts";
import { useAmbient } from "../ui/ambient.tsx";
import { Empty, Failure, PosterGrid, PosterShelf, Loading, ShowQuality, usePlay } from "../ui/cards.tsx";
import { Icon } from "../ui/icons.tsx";

function GridPage({ title, query, none, action }: { title: string; query: { data?: Item[]; isPending: boolean; isError: boolean; error: unknown; refetch: () => unknown }; none: string; action?: React.ReactNode }) {
  const { index } = useLibrary(), items = index.unique(query.data ?? []);
  useAmbient();
  return (
    <main className="page"><header className="page-head"><h1>{title}</h1>{action}</header>
      {query.isPending ? <Loading /> : query.isError ? <Failure error={query.error} retry={() => void query.refetch()} /> : items.length ? <div className="inset"><PosterGrid items={items} /></div> : <Empty title={none} />}
    </main>
  );
}

/** A row can come from several libraries at once, so its page takes several addresses. */
export const morePath = (title: string, keys: string[]) => (keys.length ? `/more?${new URLSearchParams([["title", title], ...keys.map((k) => ["key", k])])}` : undefined);
export function HubPage() {
  const server = useServer(), [params] = useSearchParams();
  // The paths come from the address bar, so only allow the two places hubs live.
  const keys = params.getAll("key").filter((k) => /^\/(library\/(sections|metadata|collections)|hubs)\//.test(k) && !k.includes("..")).slice(0, 20);
  return <GridPage title={params.get("title") ?? "More"} none="Nothing here" query={useQuery({ queryKey: ["more", server.id, keys], queryFn: () => (keys.length ? server.personal?.atAll(keys) ?? [] : []) })} />;
}
export function Person() {
  const server = useServer(), { id = "" } = useParams(), [params] = useSearchParams();
  return <GridPage title={params.get("name") ?? "Filmography"} none="Nothing in this library" query={useQuery({ queryKey: ["person", server.id, id], queryFn: () => server.personal?.person(id) ?? [] })} />;
}
export function Playlists() {
  const server = useServer();
  return <GridPage title="Playlists" none="No video playlists yet" query={useQuery({ queryKey: ["playlists", server.id], queryFn: () => server.personal?.playlists() ?? [] })} />;
}
export function PlaylistPage() {
  const server = useServer(), { key = "" } = useParams(), play = usePlay(), items = useQuery({ queryKey: ["playlist", server.id, key], queryFn: () => server.personal?.playlistItems(key) ?? [] });
  const all = useQuery({ queryKey: ["playlists", server.id], queryFn: () => server.personal?.playlists() ?? [] }).data, first = items.data?.find((i) => !i.viewCount) ?? items.data?.[0];
  return <GridPage title={all?.find((p) => p.ratingKey === key)?.title ?? "Playlist"} none="This playlist is empty" query={items} action={first && <button className="button primary" onClick={() => void play(first, `?playlist=${encodeURIComponent(key)}`)}><Icon name="play" size={18} />Play</button>} />;
}

export function WatchlistPage() {
  const query = useWatchlist(), all = useOwned(query.data), here = all.flatMap((w) => w.owned ?? []), away = all.filter((w) => !w.owned).map((w) => w.item);
  useAmbient();
  return (
    <main className="page"><header className="page-head"><h1>Watchlist</h1></header>
      {query.isPending && query.fetchStatus !== "idle" ? <Loading /> : query.isError ? <Failure error={query.error} retry={() => void query.refetch()} /> : !all.length ? <Empty title="Your watchlist is empty" detail="Add films and series from the menu on any poster." /> : <>
        {here.length > 0 && <div className="inset"><PosterGrid items={here} /></div>}
        {away.length > 0 && <section className="inset missing"><h2>Not in your library</h2><ul>{away.map((i) => <li key={i.ratingKey}><b>{i.title}</b><span>{i.year}</span><button className="icon-button" aria-label={`Remove ${i.title}`} onClick={() => void setWatchlisted(false, i)}><Icon name="close" size={16} /></button></li>)}</ul></section>}
      </>}
    </main>
  );
}

const searchKey = (server: string, q: string) => ["search", server, q];
/** True from the first keystroke until results for exactly that text are on screen. */
export function useSearching() {
  const server = useServer(), [params] = useSearchParams(), q = (params.get("q") ?? "").trim(), state = useQuery({ queryKey: searchKey(server.id, q), queryFn: skipToken });
  return useLocation().pathname === "/search" && q.length > 1 && !state.data && !state.isError;
}
export function Search() {
  const server = useServer(), { index } = useLibrary(), [params, setParams] = useSearchParams(), text = params.get("q") ?? "", q = text.trim(), searching = useSearching();
  const hubs = useQuery({ queryKey: searchKey(server.id, q), queryFn: async ({ signal }) => { await new Promise((r) => setTimeout(r, 180)); signal.throwIfAborted(); return server.search(q, signal); }, enabled: q.length > 1, placeholderData: keepPreviousData });
  const rows = (hubs.data ?? []).map((h) => ({ ...h, Metadata: index.unique(h.Metadata!) }));
  useAmbient(rows[0]?.Metadata[0]?.UltraBlurColors);
  return (
    <main className="page search-page">
      {/* The bar holds the search field on wide screens. Phones get their own. */}
      <label className="search big" data-searching={searching}><Icon name="search" /><input type="search" placeholder="Search your library" aria-label="Search your library" value={text} onChange={(e) => setParams(e.target.value ? { q: e.target.value } : {}, { replace: true })} /></label>
      <ShowQuality value={true}>
        {q.length < 2 ? <Empty title="Find something to watch" detail="Films, series, episodes and collections." /> : hubs.isError ? <Failure error={hubs.error} retry={() => void hubs.refetch()} />
          : rows.length ? <div className="rows flat results" aria-busy={searching}>{rows.map((h) => <PosterShelf key={h.hubIdentifier} title={h.title} items={h.Metadata} />)}</div> : !searching && <Empty title={`Nothing called “${q}”`} />}
      </ShowQuality>
    </main>
  );
}

export function Browse() {
  const sections = useSections(), server = useServer();
  useAmbient();
  return <main className="page"><nav className="big-links" aria-label="Library">{[...sections.map((s) => [`/library/${s.key}`, s.title]), ...(server.personal ? [["/watchlist", "Watchlist"], ["/playlists", "Playlists"]] : [])].map(([to, title]) => <Link key={to} to={to!} viewTransition>{title}</Link>)}</nav></main>;
}
