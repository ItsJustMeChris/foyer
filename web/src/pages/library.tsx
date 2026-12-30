import { useQuery } from "@tanstack/react-query";
import { useCallback, useEffect, useMemo, useReducer, useRef } from "react";
import { Link, useParams, useSearchParams } from "react-router";
import { browseRows, inSection, today } from "../lists/browse.ts";
import type { FilterValue, Item, Kind } from "../plex/types.ts";
import { useLibrary, useSections } from "../state/library.tsx";
import { queries, useServer } from "../state/session.ts";
import { settings } from "../state/settings.ts";
import { report } from "../state/store.ts";
import { useAmbient } from "../ui/ambient.tsx";
import { Empty, Failure, Loading, LongGrid, PosterGrid, PosterShelf } from "../ui/cards.tsx";
import { Icon } from "../ui/icons.tsx";
import { openMenu } from "../ui/menu.tsx";
import { morePath } from "./lists.tsx";


const sorts = [["addedAt:desc", "Recently added"], ["titleSort", "Title"], ["originallyAvailableAt:desc", "Release date"], ["audienceRating:desc", "Rating"], ["lastViewedAt:desc", "Last watched"]] as const;
const views = [["all", "All"], ["browse", "Browse"], ["collections", "Collections"]] as const;

export function LibraryPage() {
  const { key = "" } = useParams(), [params, setParams] = useSearchParams(), sections = useSections(), section = sections.find((s) => s.key === key), server = useServer();
  // Remembered for each library. An address that names a view wins.
  const { libraryViews } = settings.use(), spot = `${server.id}:${key}`, view = params.get("view") ?? libraryViews[spot] ?? "all", row = params.get("row");
  const show = (v: string) => { settings.set({ libraryViews: { ...libraryViews, [spot]: v } }); setParams({ view: v }, { replace: true }); };
  useAmbient();
  if (!section) return <main className="page"><Loading /></main>;
  return (
    <main className="page" key={key}>
      <header className="page-head"><h1>{section.title}</h1>
        <div className="segments" role="group" aria-label="View">{views.filter(([v]) => server.personal || v !== "collections").map(([v, label]) => <button key={v} aria-pressed={view === v} onClick={() => show(v)}>{label}</button>)}</div>
      </header>
      {view === "browse" ? (row ? <BrowseGrid section={key} row={row} /> : <Browse section={key} name={section.title} />) : view === "collections" ? <Collections section={key} /> : <All section={key} kind={section.type === "show" ? "show" : "movie"} />}
    </main>
  );
}

function All({ section, kind }: { section: string; kind: Kind }) {
  const server = useServer(), PAGE = server.pageSize, [params, setParams] = useSearchParams(), [, redraw] = useReducer((n: number) => n + 1, 0);
  const sort = params.get("sort") ?? "addedAt:desc", genre = params.get("genre") ?? "", year = params.get("year") ?? "", unwatched = params.has("unwatched");
  const values = (f: string) => ({ queryKey: ["filters", server.id, section, f], queryFn: () => server.personal?.filterValues(section, f, kind) ?? [], staleTime: Infinity });
  const genres = useQuery(values("genre")).data ?? [], years = useQuery(values("year")).data ?? [];
  const base = ["grid", server.id, section, sort, genre, year, unwatched], id = base.join();
  const load = useCallback((page: number) => ({
    queryKey: [...base, page], staleTime: 5 * 60_000,
    queryFn: () => server.items(section, kind, { sort, genre: genre || undefined, year: year || undefined, ...(unwatched && { [kind === "show" ? "unwatchedLeaves" : "unwatched"]: 1 }) }, page * PAGE, PAGE),
    // eslint-disable-next-line react-hooks/exhaustive-deps -- `id` stands for every part of `base`
  }), [id, server, kind]);
  const first = useQuery(load(0)), asked = useRef(new Set<string>());
  const page = (n: number) => queries.getQueryData<{ items: Item[]; total: number }>([...base, n]);
  const need = useCallback((from: number, to: number) => {
    for (let n = Math.floor(from / PAGE); n <= Math.floor((to - 1) / PAGE); n++) {
      const tag = `${id}:${n}`;
      if (n === 0 || asked.current.has(tag)) continue;
      asked.current.add(tag);
      queries.fetchQuery(load(n)).then(redraw, (e) => { asked.current.delete(tag); report(e); });
    }
  }, [id, load]);
  const change = (name: string, value?: string) => setParams((p) => { value ? p.set(name, value) : p.delete(name); return p; }, { replace: true });
  const filter = (name: string, label: string, all: FilterValue[], now: string) => (
    <button className="chip" aria-haspopup="menu" data-on={!!now} onClick={(e) => openMenu(e, [{ label: `Any ${name}`, checked: !now, act: () => change(name) }, "divider", ...all.map((v) => ({ label: v.title, checked: v.key === now, act: () => change(name, v.key) }))])}>{all.find((v) => v.key === now)?.title ?? label}<Icon name="down" size={14} /></button>
  );
  const total = first.data?.total ?? 0;
  useEffect(() => { asked.current.clear(); }, [first.dataUpdatedAt]);
  return (
    <>
      <div className="filters">
        <button className="chip" aria-haspopup="menu" onClick={(e) => openMenu(e, sorts.filter(([v]) => server.personal || v !== "lastViewedAt:desc").map(([v, label]) => ({ label, checked: v === sort, act: () => change("sort", v) })))}>{sorts.find(([v]) => v === sort)?.[1] ?? "Sort"}<Icon name="down" size={14} /></button>
        {genres.length > 0 && filter("genre", "Genre", genres, genre)}{years.length > 0 && filter("year", "Year", years, year)}
        {server.personal && <button className="chip" aria-pressed={unwatched} data-on={unwatched} onClick={() => change("unwatched", unwatched ? undefined : "1")}>Unwatched</button>}
        {first.data && <span className="count">{total.toLocaleString()} {kind === "show" ? "series" : total === 1 ? "film" : "films"}</span>}
      </div>
      {first.isPending ? <Loading /> : first.isError ? <Failure error={first.error} retry={() => void first.refetch()} /> : total ? <div className="inset"><LongGrid key={id} total={total} need={need} item={(i) => page(Math.floor(i / PAGE))?.items[i % PAGE]} /></div>
        : <Empty title="Nothing matches"><button className="button quiet" onClick={() => setParams({ view: "all" }, { replace: true })}>Clear filters</button></Empty>}
    </>
  );
}

function useBrowseRows(section: string) {
  const { index, ready } = useLibrary();
  return useMemo(() => (ready ? browseRows(inSection(index, section), today()) : undefined), [index, ready, section]);
}
/** Foyer's own rows, from the saved index so they're there at once, then the ones Plex suggests. */
function Browse({ section, name }: { section: string; name: string }) {
  const server = useServer(), { index } = useLibrary(), rows = useBrowseRows(section), q = useQuery({ queryKey: ["hubs", server.id, section], queryFn: () => server.sectionHubs(section) });
  if (!rows && q.isPending) return <Loading />;
  if (!rows?.length && q.isError) return <Failure error={q.error} retry={() => void q.refetch()} />;
  if (rows && !rows.length && q.data && !q.data.length) return <Empty title="Nothing to browse yet" detail={`Rows appear here once ${name} has a few more titles. Everything it has now is under All.`} />;
  return (
    <div className="rows flat">
      {rows?.map((r) => <PosterShelf key={r.id} title={r.title} items={r.items} to={r.all.length > r.items.length ? `?${new URLSearchParams({ view: "browse", row: r.id })}` : undefined} />)}
      {q.data?.map((h) => <PosterShelf key={h.hubIdentifier} title={h.title} items={index.unique(h.Metadata!)} to={h.more && h.key ? morePath(h.title, [h.key]) : undefined} />)}
      {(q.isPending || !rows) && <p className="inset more-coming" role="status">{rows ? "Loading more…" : "Reading your library…"}</p>}
      {q.isError && <p className="inset more-coming">More rows couldn't load. {(q.error as Error).message}<button className="button quiet" onClick={() => void q.refetch()}>Try again</button></p>}
    </div>
  );
}
function BrowseGrid({ section, row }: { section: string; row: string }) {
  const rows = useBrowseRows(section), found = rows?.find((r) => r.id === row);
  if (!rows) return <Loading />;
  if (!found) return <Empty title="Nothing here"><Link className="button quiet" to="?view=browse" replace>Back to Browse</Link></Empty>;
  return <div className="inset"><h2 className="row-title">{found.title}</h2><PosterGrid items={found.all} /></div>;
}
function Collections({ section }: { section: string }) {
  const server = useServer(), q = useQuery({ queryKey: ["collections", server.id, section], queryFn: () => server.personal?.collections(section) ?? [] });
  if (q.isPending) return <Loading />;
  if (q.isError) return <Failure error={q.error} retry={() => void q.refetch()} />;
  return q.data.length ? <div className="inset"><PosterGrid items={q.data} /></div> : <Empty title="No collections" detail="Collections you make in Plex show up here." />;
}
