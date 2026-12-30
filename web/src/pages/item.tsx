import { useQuery } from "@tanstack/react-query";
import { Fragment } from "react";
import { Link, Navigate, useNavigate, useParams, useSearchParams } from "react-router";
import { copyDetail, copyName } from "../lists/copies.ts";
import { backdrop, type Item, isWatched, mediaSummary, onDeck, progress, runtime, type Tag } from "../plex/types.ts";
import { setWatchlisted, toggleWatched, useCopies, useLibrary, useSections, useWatchlist } from "../state/library.tsx";
import { useServer } from "../state/session.ts";
import { useAmbient } from "../ui/ambient.tsx";
import { Failure, Loading, Picture, PosterGrid, PosterShelf, Shelf, StillCard, useItemMenu, usePlay } from "../ui/cards.tsx";
import { Facts, PlayButton, TitleArt } from "../ui/hero.tsx";
import { Icon } from "../ui/icons.tsx";
import { openMenu } from "../ui/menu.tsx";

export function ItemPage() {
  const server = useServer(), { key = "" } = useParams(), q = useQuery({ queryKey: ["item", server.id, key], queryFn: () => server.item(key) });
  useAmbient(q.data?.UltraBlurColors);
  if (q.isPending) return <main className="page"><Loading /></main>;
  if (q.isError) return <main className="page"><Failure error={q.error} retry={() => void q.refetch()} /></main>;
  if (q.data.type === "season" && q.data.parentRatingKey) return <Navigate to={`/item/${q.data.parentRatingKey}?season=${key}`} replace />;
  return <Detail key={key} item={q.data} />;
}

function Detail({ item }: { item: Item }) {
  const server = useServer(), watchlist = useWatchlist(), menu = useItemMenu(), [params, setParams] = useSearchParams();
  const related = useQuery({ queryKey: ["related", server.id, item.ratingKey], queryFn: () => server.related(item.ratingKey), enabled: item.type === "movie" || item.type === "show" }).data ?? [];
  const listed = watchlist.data?.some((w) => w.guid === item.guid), title = item.type === "movie" || item.type === "show", copies = useCopies(item).data ?? [], copy = copies.find((c) => c.id === params.get("copy")) ?? copies[0], extras = item.Extras?.Metadata ?? [];
  // The same series in other libraries, which may hold different episodes.
  const { index } = useLibrary(), sections = useSections(), go = useNavigate(), others = item.type === "show" && index.merging ? index.copies(item) : [], shelf = (i: Item) => sections.find((s) => s.key === String(i.librarySectionID))?.title ?? "Library";
  return (
    <main className="page has-hero detail">
      <section className="hero">
        <div className="backdrop"><Picture path={backdrop(item)} width={1600} height={900} eager /></div>
        <div className="lead">
          {item.type === "episode" ? <><Link className="series-link" to={`/item/${item.grandparentRatingKey}`} viewTransition><TitleArt item={item} /></Link><h2 className="episode-title">{item.title}</h2></> : <TitleArt item={item} />}
          <Facts item={item} quality={copy?.quality} />
          {item.tagline && <p className="tagline">{item.tagline}</p>}
          {item.summary && <p className="summary full">{item.summary}</p>}
          <div className="actions">
            <PlayButton item={item} copy={copy} />
            {title && watchlist.data && <button className="button quiet" aria-pressed={listed} onClick={() => void setWatchlisted(!listed, item)}><Icon name={listed ? "check" : "plus"} size={18} />Watchlist</button>}
            {server.personal && item.type !== "collection" && <button className="button quiet" aria-pressed={isWatched(item)} onClick={() => void toggleWatched(server, item)}><Icon name="check" size={18} />{isWatched(item) ? "Watched" : "Mark watched"}</button>}
            {item.type === "episode" && <Link className="button quiet" to={`/item/${item.grandparentRatingKey}?season=${item.parentRatingKey}`}>All episodes</Link>}
            {copies.length > 1 && copy && <button className="button quiet" aria-haspopup="menu" title="Choose which copy to play" onClick={(e) => openMenu(e, copies.map((c) => ({ label: copyName(c), hint: copyDetail(c), checked: c === copy, act: () => setParams({ copy: c.id }, { replace: true, preventScrollReset: true }) })))}>{copyName(copy)}<Icon name="down" size={16} /></button>}
            {others.length > 1 && <button className="button quiet" aria-haspopup="menu" title="This series is in several libraries" onClick={(e) => openMenu(e, others.map((o) => ({ label: shelf(o), hint: `${o.leafCount ?? 0} episodes`, checked: o.ratingKey === item.ratingKey, act: () => go(`/item/${o.ratingKey}`, { replace: true }) })))}>{shelf(item)}<Icon name="down" size={16} /></button>}
            <button className="icon-button" aria-label="More" onClick={(e) => menu(e, item)}><Icon name="more" /></button>
          </div>
          {copy && <p className="tech">{[mediaSummary(copy.media), copyDetail(copy)].filter(Boolean).join(" · ")}</p>}
        </div>
      </section>
      <Credits item={item} />
      {item.type === "show" && <Seasons show={item} />}
      <div className="rows flat">
        {item.type === "episode" && <SeasonShelf item={item} />}
        {!!item.Role?.length && <Shelf title="Cast" className="cast">{item.Role.slice(0, 24).map((r) => <Link key={`${r.id}${r.role}`} to={personPath(r)} viewTransition className="person"><span className="face">{r.thumb?.startsWith("http") ? <img src={r.thumb} alt="" loading="lazy" /> : r.tag.split(" ").map((w) => w[0]).slice(0, 2).join("")}</span><b>{r.tag}</b><small>{r.role}</small></Link>)}</Shelf>}
        {extras.length > 0 && <Shelf title="Trailers and extras">{extras.map((x) => <StillCard key={x.ratingKey} item={x} />)}</Shelf>}
        {related.map((h) => <PosterShelf key={h.hubIdentifier} title={h.title} items={index.unique(h.Metadata!)} />)}
      </div>
      {item.type === "collection" && <CollectionItems item={item} />}
    </main>
  );
}

const personPath = (p: Tag) => `/person/${p.id}?name=${encodeURIComponent(p.tag)}`;
/** The credits, set the way they are at the foot of a film poster. */
function Credits({ item }: { item: Item }) {
  const people = (all?: Tag[], max = 3) => all?.slice(0, max).map((p, i) => <Fragment key={`${p.id}${i}`}>{i > 0 && " "}<Link to={personPath(p)} viewTransition>{p.tag}</Link></Fragment>);
  if (!item.Director?.length && !item.Role?.length) return null;
  return (
    <p className="credits">
      {item.studio && <><b>{item.studio}</b> <i>{item.type === "show" ? "presents a series" : "presents"}</i> </>}
      {!!item.Director?.length && <><i>{item.type === "episode" ? "directed by" : item.type === "show" ? "from" : "a film by"}</i> {people(item.Director)} </>}
      {!!item.Role?.length && <><i>starring</i> {people(item.Role, 6)} </>}
      {!!item.Writer?.length && <><i>written by</i> {people(item.Writer)}</>}
    </p>
  );
}

function Seasons({ show }: { show: Item }) {
  const server = useServer(), [params, setParams] = useSearchParams(), seasons = (useQuery({ queryKey: ["children", server.id, show.ratingKey], queryFn: () => server.children(show.ratingKey) }).data ?? []).filter((s) => s.type === "season");
  const chosen = seasons.find((s) => s.ratingKey === (params.get("season") ?? onDeck(show)?.parentRatingKey)) ?? seasons.find((s) => (s.index ?? 0) > 0) ?? seasons[0];
  const episodes = useQuery({ queryKey: ["children", server.id, chosen?.ratingKey], queryFn: () => server.children(chosen!.ratingKey), enabled: !!chosen });
  if (!chosen) return null;
  return (
    <section className="seasons inset" aria-label="Episodes">
      <div className="season-tabs" role="group" aria-label="Season">{seasons.map((s) => <button key={s.ratingKey} aria-pressed={s === chosen} onClick={() => setParams({ season: s.ratingKey }, { replace: true, preventScrollReset: true })}>{s.title}</button>)}</div>
      {episodes.isPending ? <Loading /> : <ol className="episodes">{episodes.data?.map((e) => <Episode key={e.ratingKey} item={e} />)}</ol>}
    </section>
  );
}
function Episode({ item }: { item: Item }) {
  const play = usePlay(), menu = useItemMenu();
  return (
    <li onContextMenu={(e) => menu(e, item)} data-watched={isWatched(item)}>
      <button className="frame" aria-label={`Play ${item.title}`} onClick={() => void play(item)}><Picture path={item.thumb} width={320} height={180} /><Icon name="play" size={26} />{progress(item) > 0 && <span className="progress"><i style={{ width: `${progress(item) * 100}%` }} /></span>}</button>
      <div><h3><span>{item.index}</span><Link to={`/item/${item.ratingKey}`} viewTransition>{item.title}</Link></h3><p className="meta">{runtime(item)}{isWatched(item) && <><Icon name="check" size={14} />Watched</>}</p>{item.summary && <p>{item.summary}</p>}</div>
      <button className="icon-button" aria-label={`More for ${item.title}`} onClick={(e) => menu(e, item)}><Icon name="more" size={18} /></button>
    </li>
  );
}
function SeasonShelf({ item }: { item: Item }) {
  const server = useServer(), all = useQuery({ queryKey: ["children", server.id, item.parentRatingKey], queryFn: () => server.children(item.parentRatingKey!), enabled: !!item.parentRatingKey }).data ?? [];
  const after = all.filter((e) => (e.index ?? 0) > (item.index ?? 0));
  return after.length ? <Shelf title={`Later in ${item.parentTitle ?? "this season"}`}>{after.map((e) => <StillCard key={e.ratingKey} item={{ ...e, art: e.thumb }} />)}</Shelf> : null;
}
function CollectionItems({ item }: { item: Item }) {
  const server = useServer(), { index } = useLibrary(), q = useQuery({ queryKey: ["collection", server.id, item.ratingKey], queryFn: () => server.personal?.collectionItems(item.ratingKey) ?? [] });
  return q.isPending ? <Loading /> : <div className="inset"><PosterGrid items={index.unique(q.data ?? [])} /></div>;
}
