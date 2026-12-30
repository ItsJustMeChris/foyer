import { type CSSProperties, type MouseEvent, type ReactNode, createContext, useCallback, useContext, useEffect, useRef, useState } from "react";
import { Link, useNavigate } from "react-router";
import { playable, removeFromDeck, setWatchlisted, toggleWatched, useLibrary, useQuality, useWatchlist } from "../state/library.tsx";
import { type Quality, qualityLabel, rangeLabel, resolutionLabel } from "../lists/copies.ts";
import { useServer } from "../state/session.ts";
import { notify, report } from "../state/store.ts";
import { displayTitle, type Item, isWatched, poster, progress, remaining, still, subtitle, unwatched } from "../plex/types.ts";
import { Icon } from "./icons.tsx";
import { openMenu } from "./menu.tsx";

export function Picture({ path, width, height, className, eager }: { path?: string; width: number; height: number; className?: string; eager?: boolean }) {
  const server = useServer(), [state, setState] = useState<"wait" | "in" | "none">("wait");
  const seen = useCallback((el: HTMLImageElement | null) => { if (el?.complete && el.naturalWidth) setState("in"); }, []);
  const src = server.image(path, width, height);
  if (!src || state === "none") return <span className={`picture empty ${className ?? ""}`} />;
  // A second size keeps artwork sharp on dense screens without over-fetching on ordinary ones.
  return <img ref={seen} key={path} className={`picture ${state} ${className ?? ""}`} src={src} srcSet={`${server.image(path, width, height)} 1x, ${server.image(path, width * 2, height * 2)} 2x`} alt="" loading={eager ? "eager" : "lazy"} decoding="async" onLoad={() => setState("in")} onError={() => setState("none")} />;
}

export const itemPath = (i: Item) => (i.type === "playlist" ? `/playlist/${i.ratingKey}` : `/item/${i.ratingKey}`);

export function usePlay() {
  const server = useServer(), go = useNavigate();
  return useCallback(async (item: Item, query = "") => {
    try { const it = await playable(server, item); it ? go(`/play/${it.ratingKey}${query}`) : notify("There's nothing to play there yet."); } catch (e) { report(e); }
  }, [server, go]);
}

export function useItemMenu() {
  const server = useServer(), go = useNavigate(), play = usePlay(), watchlist = useWatchlist();
  return (e: MouseEvent<HTMLElement>, item: Item, inDeck = false) => {
    const listed = watchlist.data?.some((w) => w.guid === item.guid), title = item.type === "movie" || item.type === "show";
    openMenu(e, [
      { label: item.viewOffset ? "Resume" : "Play", icon: "play", act: () => void play(item) },
      !!item.viewOffset && { label: "Play from the start", icon: "back10", act: () => void play(item, "?start=0") },
      { label: "Details", icon: "info", act: () => go(itemPath(item)) },
      item.type === "episode" && !!item.grandparentRatingKey && { label: "Go to series", icon: "right", act: () => go(`/item/${item.grandparentRatingKey}`) },
      !!server.personal && item.type !== "collection" && item.type !== "playlist" && "divider",
      !!server.personal && item.type !== "collection" && item.type !== "playlist" && { label: isWatched(item) ? "Mark as unwatched" : "Mark as watched", icon: "check", act: () => void toggleWatched(server, item) },
      title && !!watchlist.data && { label: listed ? "Remove from watchlist" : "Add to watchlist", icon: "bookmark", act: () => void setWatchlisted(!listed, item) },
      !!server.personal && inDeck && { label: "Remove from Continue watching", icon: "close", act: () => void removeFromDeck(server, item) },
    ]);
  };
}

/** The strip across the top of a disc case: foil on black for 4K, blue for HD. */
export function QualityBanner({ quality: q }: { quality: Quality }) {
  const kind = q.lines >= 2160 ? ["silver", "gold", "prism"][q.range] : q.lines >= 1080 ? "blue" : "grey";
  return <span className={`quality ${kind}`}><b>{resolutionLabel(q)}</b>{q.range > 0 && <i>{rangeLabel(q)}</i>}</span>;
}
/** Puts a banner on every title, not just the ones with several copies. */
export const ShowQuality = createContext(false);
function useBanner(item: Item) {
  const every = useContext(ShowQuality), { index } = useLibrary(), quality = useQuality(item);
  return quality && qualityLabel(quality) && (every || (item.type !== "episode" && index.copies(item).length > 1)) ? quality : undefined;
}

function Card({ item, children, caption, className, deck }: { item: Item; children: ReactNode; caption: ReactNode; className: string; deck?: boolean }) {
  const menu = useItemMenu(), play = usePlay(), banner = useBanner(item);
  return (
    <article className={`card ${className}`} data-banner={!!banner} onContextMenu={(e) => menu(e, item, deck)}>
      {/* Continue watching goes straight back in; everything else opens its page. */}
      <Link to={deck ? `/play/${item.ratingKey}` : itemPath(item)} viewTransition={!deck} className="art" aria-label={`${displayTitle(item)}${item.type === "episode" ? `, ${subtitle(item)}` : ""}${banner ? `, ${qualityLabel(banner)}` : ""}`}>
        {children}
        {banner && <QualityBanner quality={banner} />}
        {progress(item) > 0 && <span className="progress"><i style={{ width: `${progress(item) * 100}%` }} /></span>}
        {isWatched(item) ? <span className="badge" title="Watched"><Icon name="check" size={13} /></span> : unwatched(item) > 0 && <span className="badge count" title={`${unwatched(item)} unwatched`}>{unwatched(item)}</span>}
      </Link>
      <button className="quick play" aria-label={`Play ${displayTitle(item)}`} onClick={() => void play(item)}><Icon name="play" size={18} /></button>
      <button className="quick more" aria-label={`More for ${displayTitle(item)}`} onClick={(e) => menu(e, item, deck)}><Icon name="more" size={16} /></button>
      <div className="caption">{caption}</div>
    </article>
  );
}
export const PosterCard = ({ item }: { item: Item }) => <Card item={item} className="poster" caption={<><b>{displayTitle(item)}</b><span>{subtitle(item)}</span></>}><Picture path={poster(item)} width={220} height={330} /><span className="fallback">{displayTitle(item)}</span></Card>;
export const StillCard = ({ item, deck }: { item: Item; deck?: boolean }) => <Card item={item} deck={deck} className="still" caption={<><b>{displayTitle(item)}</b><span>{[item.type === "episode" ? subtitle(item) : "", deck ? remaining(item) : ""].filter(Boolean).join(" · ")}</span></>}><Picture path={deck ? still(item) : (item.art ?? still(item))} width={360} height={203} /></Card>;

/** A titled row that scrolls sideways. */
export function Shelf({ title, to, children, className = "" }: { title: string; to?: string; children: ReactNode; className?: string }) {
  const track = useRef<HTMLDivElement>(null), [edge, setEdge] = useState({ left: false, right: false });
  const measure = useCallback(() => { const t = track.current; if (t) setEdge({ left: t.scrollLeft > 8, right: t.scrollLeft + t.clientWidth < t.scrollWidth - 8 }); }, []);
  useEffect(() => { const t = track.current; if (!t) return; const seen = new ResizeObserver(measure); seen.observe(t); for (const c of t.children) seen.observe(c); return () => seen.disconnect(); }, [measure, children]);
  const page = (way: number) => track.current?.scrollBy({ left: way * track.current.clientWidth * 0.85, behavior: "smooth" });
  return (
    <section className={`shelf ${className}`} aria-label={title}>
      <header><h2>{to ? <Link to={to} viewTransition>{title}<Icon name="right" size={18} /></Link> : title}</h2>
        <div className="arrows" hidden={!edge.left && !edge.right}><button aria-label="Scroll back" disabled={!edge.left} onClick={() => page(-1)}><Icon name="left" size={18} /></button><button aria-label="Scroll on" disabled={!edge.right} onClick={() => page(1)}><Icon name="right" size={18} /></button></div>
      </header>
      <div className="track" ref={track} onScroll={measure}>{children}</div>
    </section>
  );
}
export const PosterShelf = ({ title, items, to }: { title: string; items: Item[]; to?: string }) => <Shelf title={title} to={to}>{items.map((i) => (i.type === "episode" || i.type === "clip" ? <StillCard key={i.ratingKey} item={i} /> : <PosterCard key={i.ratingKey} item={i} />))}</Shelf>;
export const PosterGrid = ({ items }: { items: Item[] }) => <div className="grid">{items.map((i, n) => <PosterCard key={`${i.ratingKey}-${n}`} item={i} />)}</div>;

/** A grid of any length. Only the rows near the screen exist, and pages load as they come into view. */
export function LongGrid({ total, item, need }: { total: number; item: (i: number) => Item | undefined; need: (from: number, to: number) => void }) {
  const ref = useRef<HTMLDivElement>(null), [view, setView] = useState({ from: 0, to: 0, columns: 1, row: 1 });
  useEffect(() => {
    const el = ref.current!, style = getComputedStyle(el);
    const measure = () => {
      const gap = Number.parseFloat(style.getPropertyValue("--gap-px")) || 20, wanted = Number.parseFloat(style.getPropertyValue("--poster-px")) || 160, width = el.clientWidth;
      const columns = Math.max(2, Math.floor((width + gap) / (wanted + gap))), row = ((width - gap * (columns - 1)) / columns) * 1.5 + 78, top = -el.getBoundingClientRect().top;
      const from = Math.max(0, Math.floor(top / row) - 1) * columns, to = Math.min(total, (Math.ceil((top + innerHeight) / row) + 1) * columns);
      setView((v) => (v.from === from && v.to === to && v.columns === columns && v.row === row ? v : { from, to, columns, row }));
    };
    measure();
    const seen = new ResizeObserver(measure); seen.observe(el);
    addEventListener("scroll", measure, { passive: true });
    return () => { seen.disconnect(); removeEventListener("scroll", measure); };
  }, [total]);
  const { from, to, columns, row } = view;
  useEffect(() => { if (to > from) need(from, to); }, [from, to, need]);
  return (
    <div ref={ref} className="long-grid" style={{ height: Math.ceil(total / columns) * row }}>
      <div className="grid" style={{ gridTemplateColumns: `repeat(${columns}, minmax(0, 1fr))`, gridAutoRows: row, transform: `translateY(${(from / columns) * row}px)` } as CSSProperties}>
        {Array.from({ length: Math.max(0, to - from) }, (_, n) => { const it = item(from + n); return it ? <PosterCard key={from + n} item={it} /> : <div key={from + n} className="card poster"><span className="art picture empty" /></div>; })}
      </div>
    </div>
  );
}

export const Empty = ({ title, detail, children }: { title: string; detail?: string; children?: ReactNode }) => <div className="empty-state"><h2>{title}</h2>{detail && <p>{detail}</p>}{children}</div>;
export const Loading = () => <div className="loading" role="status" aria-label="Loading"><i /></div>;
export const Failure = ({ error, retry }: { error: unknown; retry?: () => void }) => <Empty title="That didn't load" detail={(error as Error)?.message}>{retry && <button className="button quiet" onClick={retry}>Try again</button>}</Empty>;
