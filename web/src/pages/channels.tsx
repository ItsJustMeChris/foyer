import { type CSSProperties, useCallback, useEffect, useMemo, useRef, useState } from "react";
import { Link, useParams, useSearchParams, useViewTransitionState } from "react-router";
import { type Channel, layout, openingOf } from "../lists/channels.ts";
import type { ListEntry } from "../lists/lists.ts";
import { useChannel, useChannels, useDeck } from "../state/library.tsx";
import { settings } from "../state/settings.ts";
import { notify } from "../state/store.ts";
import { useAmbient } from "../ui/ambient.tsx";
import { Empty, Failure, Loading, Picture, PosterCard, PosterGrid, PosterShelf, Shelf, StillCard } from "../ui/cards.tsx";
import { Hero } from "../ui/hero.tsx";
import { Icon } from "../ui/icons.tsx";
import { Opening } from "../ui/opening.tsx";

export const channelStyle = (c: Channel) => ({ "--accent": c.accent, "--ink": c.ink }) as CSSProperties;

/** The channel's best-ranked artwork, dipped in its colour. */
export function ChannelTile({ channel, art, count, link = true }: { channel: Channel; art?: string; count?: string; link?: boolean }) {
  const to = `/channel/${channel.id}`, opening = useViewTransitionState(to);
  const face = <><Picture path={art} width={480} height={270} /><span className={`wordmark ${channel.style}`}>{channel.wordmark || "Untitled"}</span></>;
  return (
    <div className="tile-wrap" style={{ ...channelStyle(channel), viewTransitionName: opening ? "channel" : undefined }}>
      {link ? <Link className="tile" to={to} viewTransition aria-label={channel.name}>{face}</Link> : <div className="tile">{face}</div>}
      {count !== undefined && <p>{count}</p>}
    </div>
  );
}

export function ChannelsPage() {
  const all = useChannels();
  useAmbient();
  return (
    <main className="page">
      <header className="page-head"><h1>Channels</h1><Link className="button quiet" to="/channel/new/edit"><Icon name="plus" size={18} />New channel</Link></header>
      <div className="inset tiles">{all.map(({ channel, contents }) => <ChannelTile key={channel.id} channel={channel} art={contents?.items.find((i) => i.art)?.art} count={contents ? `${contents.items.length} in your library` : "Matching…"} />)}</div>
      {!all.length && <Empty title="No channels" detail="A channel turns lists and studios into a small streaming service made of your own library." />}
    </main>
  );
}

/** Channels whose opening has played this visit. */
export const seen = new Set<string>();
export function ChannelPage() {
  const { id } = useParams(), channel = settings.use().channels.find((c) => c.id === id);
  return channel ? <ChannelView key={channel.id} channel={channel} /> : <main className="page"><Empty title="That channel is gone"><Link className="button quiet" to="/channels">All channels</Link></Empty></main>;
}

/** A small app inside the app: its own colour, wordmark, sections and rows. */
function ChannelView({ channel }: { channel: Channel }) {
  const q = useChannel(channel), deck = useDeck(), [params] = useSearchParams(), tab = params.get("tab") ?? "", missing = useRef<HTMLDialogElement>(null);
  const [intro, setIntro] = useState(() => settings.get().intros && openingOf(channel) !== "none" && !seen.has(channel.id) && !matchMedia("(prefers-reduced-motion: reduce)").matches);
  const over = useCallback(() => setIntro(false), []);
  const view = useMemo(() => q.data && layout(channel, q.data, deck), [channel, q.data, deck]);
  useEffect(() => { seen.add(channel.id); }, [channel.id]);
  useAmbient();
  const grid = (items = view?.films ?? [], none: string) => (items.length ? <div className="inset"><PosterGrid items={items} /></div> : <Empty title={none} />);
  return (
    <main className={`page channel ${tab ? "" : "has-hero"}`} style={channelStyle(channel)}>
      {intro && <Opening channel={channel} done={over} />}
      {q.isError ? <Failure error={q.error} retry={() => void q.refetch()} /> : !view ? <Loading /> : !q.data?.items.length ? <Empty title="Nothing to show yet" detail={`None of the titles on ${channel.name}’s lists are in your library.`}><Link className="button primary" to="edit">Edit channel</Link></Empty>
        : tab === "films" ? grid(view.films, "No films here") : tab === "series" ? grid(view.series, "No series here") : tab === "new" ? grid(view.newest, "Nothing new") : <>
          {view.featured.length > 0 && <Hero items={view.featured} />}
          <div className="rows">
            {view.continuing.length > 0 && <Shelf title="Continue watching">{view.continuing.map((i) => <StillCard key={i.ratingKey} item={i} deck />)}</Shelf>}
            {view.top.length >= 5 && <Shelf title={`Top ${view.top.length} in your library`} className="ranked">{view.top.map((i, n) => <div key={i.ratingKey} className="rank" data-wide={n > 8}><span aria-hidden="true">{n + 1}</span><PosterCard item={i} /></div>)}</Shelf>}
            {view.rows.map((r) => <PosterShelf key={r.title} title={r.title} items={r.items.slice(0, 30)} to={r.title === "Films" ? "?tab=films" : r.title === "Series" ? "?tab=series" : undefined} />)}
          </div></>}
      {q.data && (q.data.missing.length > 0 || q.data.errors.length > 0) && <footer className="channel-foot">
        {q.data.missing.length > 0 && <button onClick={() => missing.current?.showModal()}>{q.data.missing.length.toLocaleString()} listed titles aren't in your library</button>}
        {q.data.errors.map((e) => <p key={e}><Icon name="warn" size={15} />{e}</p>)}
      </footer>}
      <Missing ref={missing} name={channel.name} entries={q.data?.missing ?? []} />
    </main>
  );
}

function Missing({ ref, name, entries }: { ref: React.RefObject<HTMLDialogElement | null>; name: string; entries: ListEntry[] }) {
  const copy = async () => { try { await navigator.clipboard.writeText(entries.flatMap((e) => e.imdb ?? []).join("\n")); notify("IMDb IDs copied."); } catch { notify("The browser didn't allow copying."); } };
  return (
    <dialog ref={ref} className="dialog" aria-label="Not in your library" onClick={(e) => e.target === e.currentTarget && e.currentTarget.close()}>
      <header><div><h2>Not in your library</h2><p>On {name}'s lists, but not on this server.</p></div><button className="button quiet" onClick={() => void copy()}>Copy IMDb IDs</button><button className="icon-button" aria-label="Close" onClick={() => ref.current?.close()}><Icon name="close" /></button></header>
      <ul>{entries.slice(0, 500).map((e, i) => <li key={i}><b>{e.title ?? e.imdb ?? `TMDB ${e.tmdb ?? e.tvdb}`}</b><span>{[e.year, e.kind === "show" ? "Series" : e.kind === "movie" ? "Film" : ""].filter(Boolean).join(" · ")}</span></li>)}</ul>
    </dialog>
  );
}
