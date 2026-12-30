import { useEffect, useLayoutEffect, useMemo, useRef, useState } from "react";
import { Icon } from "../ui/icons.tsx";
import { current, PAGE, time, useDebounce, useGuide, useStations, type Programme, type Source, type Station } from "./api.ts";
import { blocks, guideStart, viewport, type Layout } from "./layout.ts";

export interface Controls {
  source: Source;
  stars: Set<string>;
  toggle: (id: string) => void;
  play: (id: string) => void;
  now: number;
}
type Props = Controls & {edit?: () => void; paused?: boolean; playing?: string};
type Tab = "On now" | "Guide" | "Favourites";

export function Star({station, stars, toggle}: Pick<Controls,"stars"|"toggle"> & {station: Station}) {
  return <button className="icon-button tv-star" aria-pressed={stars.has(station.id)} aria-label={"Favourite " + station.name}
    onClick={() => toggle(station.id)}><Icon name="star" /></button>;
}

function Still({station, show}: {station: Station; show?: Programme}) {
  const src = show?.image || station.logo;
  return <div className="tv-still">
    <span>{station.name.slice(0, 2)}</span>
    {src && <img key={src} className={show?.image ? "tv-art" : "tv-logo"} src={src} alt="" loading="lazy"
      onError={e => {e.currentTarget.hidden = true;}}/>}
  </div>;
}

function Feature({station, listing, now, play, stars, toggle, clear}: Controls & {
  station?: Station; listing?: Programme; clear?: () => void;
}) {
  const live = !listing || (listing.start <= now && listing.end > now);
  const title = listing?.title || station?.name;
  return <section className="tv-feature">
    {listing?.image ? <img className="tv-backdrop" key={listing.image} src={listing.image} alt="" onError={e => {e.currentTarget.hidden = true;}}/> :
      station?.logo && <img className="tv-emblem" src={station.logo} key={station.logo} alt="" onError={e => {e.currentTarget.hidden = true;}}/>}
    {!station && <div className="tv-caption"><h1>Live TV</h1></div>}
    {station && <div className="tv-caption">
      <div className="tv-meta">{live ? <b className="tv-live">Live</b> : <b>Upcoming</b>}<span>{station.number} &nbsp;{listing ? station.name : station.group}</span></div>
      <h1 title={title} data-long={(title?.length || 0) > 21}>{title}</h1>
      <p>{listing ? <>{time(listing.start)} – {time(listing.end)}{live && "   ·   " + Math.ceil((listing.end-now) / 60) + " min left"}</> : "Live broadcast"}</p>
      <div className="actions">
        <button className="button primary" onClick={() => play(station.id)}><Icon name="play" size={17}/>Watch live</button>
        <Star station={station} stars={stars} toggle={toggle}/>
        {!live && <button className="button quiet" onClick={clear}>Now</button>}
      </div>
    </div>}
  </section>;
}

function useViewport(layout: Layout, key: string) {
  const scroller = useRef<HTMLDivElement>(null);
  const [box, setBox] = useState({width: 0, height: 0, top: 0});
  useLayoutEffect(() => {
    const el = scroller.current!;
    el.scrollTop = 0;
    let frame = 0;
    const measure = () => {
      const width = el.clientWidth, height = el.clientHeight, top = el.scrollTop;
      setBox(prev => {
        if (prev.width === width && prev.height === height) {
          const a = viewport(layout,width,height,prev.top), b = viewport(layout,width,height,top);
          if (a.from === b.from && a.to === b.to) return prev;
        }
        return {width, height, top};
      });
    };
    const scroll = () => { cancelAnimationFrame(frame); frame = requestAnimationFrame(measure); };
    measure();
    const observer = new ResizeObserver(measure);
    observer.observe(el);
    el.addEventListener("scroll", scroll, {passive:true});
    return () => {cancelAnimationFrame(frame); observer.disconnect(); el.removeEventListener("scroll", scroll);};
  }, [layout, key]);
  return {scroller, width: box.width, ...viewport(layout, box.width, box.height, box.top)};
}

/** The same bounded list powers the main browser and the in-player station drawer. */
export function Stations(props: Props) {
  const {source, play, stars, now, toggle, edit, paused, playing} = props;
  const [tab, setTab] = useState<Tab>("On now"), [search, type] = useState(""), [group, setGroup] = useState("");
  const [offset, shift] = useState(0);
  const groups = useMemo(() => source.groups.map(g =>
    <option key={g.id} value={g.id}>{g.name} ({g.count.toLocaleString()})</option>), [source.groups]);
  const [pinned, pin] = useState<{station: Station; programme?: Programme}>();
  const input = useRef<HTMLInputElement>(null);
  const q = useDebounce(search.trim(), 180);
  const filter = {group: group || undefined, q: q || undefined, ids: tab === "Favourites" ? [...stars] : undefined};
  const layout = playing ? "drawer" : tab === "Guide" ? "guide" : "cards";
  const {scroller, width, columns, row, from, to} = useViewport(layout, JSON.stringify([tab,group,q]));
  const first = useStations(source, filter, 0);
  const total = first.data?.total ?? 0;
  const base = Math.floor(from / PAGE) * PAGE;
  // Jumping from the top to the bottom only needs the destination page.
  const settledBase = useDebounce(base, 45);
  const page = useStations(source, filter, base, base === settledBase && base > 0 && base < total);
  const next = useStations(source, filter, base + PAGE, base === settledBase && to > base + PAGE && base + PAGE < total);
  const anchor = pinned?.station ?? first.data?.items[0];
  const visible: {station: Station; index: number}[] = [];
  for (let i = from; i < Math.min(total, to); i++) {
    const station = (i >= base + PAGE ? next : base ? page : first).data?.items[i % PAGE];
    if (station) visible.push({station, index: i});
  }
  const ids = new Set<string>();
  if (anchor && !playing) ids.add(anchor.id);
  visible.forEach(({station}) => ids.add(station.id));
  const {guide, failed} = useGuide(source, paused ? [] : [...ids]);
  const start = guideStart(now) + offset * 3600, hours = width < 620 ? 1 : width < 880 ? 2 : 3;
  const here = (now - start) / (hours * 36);
  const error = first.error || (base > 0 && page.error) || (to > base + PAGE && next.error);
  const tabs: Tab[] = source.guide && !playing ? ["On now","Guide","Favourites"] : ["On now","Favourites"];
  useEffect(() => {pin(undefined); shift(0);}, [tab, group, q]);
  useEffect(() => {
    if (paused) return;
    const focus = (e: KeyboardEvent) => {
      if (e.key === "/" && !e.ctrlKey && !e.metaKey && !(e.target instanceof HTMLInputElement) && !document.querySelector(".live-source[open]")) {
        e.preventDefault(); input.current?.focus();
      }
    };
    window.addEventListener("keydown", focus);
    return () => window.removeEventListener("keydown", focus);
  }, [paused]);
  const preview = pinned?.programme;
  const listing = preview && preview.end > now ? preview : anchor && current(guide[anchor.id], now);
  return <div className={"tv-browser tv-" + layout} role={playing ? "region" : "main"} aria-label="Live TV" inert={paused}>
    {!playing && <Feature {...props} station={anchor} listing={listing} clear={() => pin(undefined)}/>}
    <div className="tv-toolbar">
      <div className="tv-switch">{tabs.map(name => <button key={name} aria-pressed={tab === name}
        onClick={() => setTab(name)}>{name}</button>)}</div>
      <span className="tv-count">{first.data && total.toLocaleString() + (total === 1 ? " station" : " stations")}</span>
      <div className="tv-filters">
        <label className="tv-group"><select aria-label="Station group" value={group} onChange={e => setGroup(e.target.value)}>
          <option value="">All stations</option>
          {groups}
        </select><Icon name="down" size={15}/></label>
        <div className="search tv-search"><Icon name="search" size={18}/>
          <input type="search" ref={input} value={search} placeholder="Find a station" aria-label="Find a station" maxLength={256} onChange={e => type(e.target.value)}/>
          {search && <button aria-label="Clear search" onClick={() => {type("");input.current?.focus();}}><Icon name="close" size={16}/></button>}
        </div>
        {edit && <button className="button quiet tv-sources" onClick={edit} aria-label="Sources"><Icon name="edit" size={18}/><span>Sources</span></button>}
      </div>
    </div>
    {layout === "guide" && <div className="tv-timeline">
      <div className="tv-dates">
        <button aria-label="Earlier" disabled={!offset} onClick={() => shift(n => n - 1)}><Icon name="left" size={18}/></button>
        <button aria-label="Jump to now" onClick={() => shift(0)}>{offset ? "Now" : time(now)}</button>
        <button aria-label="Later" disabled={offset >= 11} onClick={() => shift(n => n + 1)}><Icon name="right" size={18}/></button>
      </div>
      {Array.from({length: hours}, (_, i) => {const at = start + i * 3600;
        return <b key={at}>{new Date(at*1000).getDate() !== new Date(now*1000).getDate() && "Tomorrow · "}{time(at)}</b>;})}
    </div>}
    {failed && <p className="tv-guide-error" role="status">Some listings are unavailable. You can still watch live.</p>}
    <div className="tv-scroll" ref={scroller} aria-label="Stations" tabIndex={0}>
      {error ? <div className="tv-empty"><p role="alert">{error.message}</p><button className="button quiet" onClick={() => {
        if (first.error) void first.refetch(); if (page.error) void page.refetch(); if (next.error) void next.refetch();
      }}>Retry</button></div> :
        first.isPending ? <p className="tv-empty">Loading stations…</p> :
        !total ? <p className="tv-empty">{tab === "Favourites" && !stars.size ? "Use the star on a station to save it here." : "No stations match these filters."}</p> :
        <div className="tv-range" style={{height: Math.ceil(total / columns) * row}}>
          {visible.map(({station, index}) => {
            const list = guide[station.id] || [], show = current(list,now);
            const cells = layout === "guide" ? blocks(list,start,hours) : [];
            const width = 100 / columns;
            return <div key={station.id} className="tv-row" data-selected={(playing || anchor?.id) === station.id}
              style={{height:row, top:Math.floor(index / columns)*row, left:index % columns * width + "%", width:width + "%"}}>
              {layout === "guide" ? <>
                <div className="tv-name">
                  <button aria-label={"Watch " + station.name} onClick={() => play(station.id)} title={station.name}>
                    <small>{station.number}</small><b>{station.name}</b></button>
                  <Star station={station} stars={stars} toggle={toggle} />
                </div>
                <div className="tv-blocks">
                  {cells.length ? cells.map(({programme: p, left, width}, i) => <button key={i}
                    title={time(p.start) + " – " + time(p.end) + " · " + p.title + (p.description ? "\n" + p.description : "")}
                    aria-pressed={anchor?.id === station.id && listing?.start === p.start} style={{left:left+"%",width:width+"%"}}
                    onClick={() => pin({station, programme:p})}>{p.title}</button>) :
                    <button className="tv-no-listing" onClick={() => play(station.id)}>{guide[station.id] ? "No listings" : "Watch live"}</button>}
                  {here >= 0 && here <= 100 && <i style={{left:here+"%"}}/>}
                </div>
              </> : <>
                <button className="tv-card" onClick={() => play(station.id)} aria-label={"Watch " + station.name}>
                  <div className="tv-cover"><Still station={station} show={show}/>
                    {show && <progress aria-label="Programme progress" max={show.end - show.start} value={now - show.start}/>}
                    {playing === station.id && <Icon name="audio" size={23}/>}
                  </div>
                  <div className="tv-label"><b>{show?.title || station.name}</b><small>{station.number} &nbsp; {show ? station.name : station.group}</small></div>
                </button>
                <Star station={station} stars={stars} toggle={toggle}/>
              </>}
            </div>;
          })}
        </div>}
    </div>
  </div>;
}
