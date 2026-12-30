import { useQuery } from "@tanstack/react-query";
import { type MouseEvent, useCallback, useDeferredValue, useEffect, useMemo, useRef, useState } from "react";
import { Link, useNavigate, useParams } from "react-router";
import { type Channel, newChannel, type Opening, openingOf, openings, type Source, sourceLabel, type Style, writePack } from "../lists/channels.ts";
import { locate, parseList, radarrLists } from "../lists/lists.ts";
import { useChannel, useLibrary, useSections } from "../state/library.tsx";
import { useServer } from "../state/session.ts";
import { saveChannel, settings } from "../state/settings.ts";
import { notify, report } from "../state/store.ts";
import { useAmbient } from "../ui/ambient.tsx";
import { Icon } from "../ui/icons.tsx";
import { openMenu } from "../ui/menu.tsx";
import { loadClip, OpeningCanvas, playsHere, saveClip } from "../ui/opening.tsx";
import { ChannelTile, seen } from "./channels.tsx";

export function download(name: string, text: string) {
  const a = document.createElement("a"); a.href = URL.createObjectURL(new Blob([text], { type: "application/json" })); a.download = name; a.click(); setTimeout(() => URL.revokeObjectURL(a.href), 1000);
}
const services = [[8, "Netflix"], [337, "Disney+"], [1899, "HBO Max"], [9, "Prime Video"], [350, "Apple TV+"], [15, "Hulu"], [531, "Paramount+"], [386, "Peacock"], [283, "Crunchyroll"], [11, "MUBI"]] as const;

export function ChannelEditor() {
  const { id = "" } = useParams(), found = settings.use().channels.find((c) => c.id === id), go = useNavigate();
  const [draft, setDraft] = useState<Channel>(() => structuredClone(found ?? newChannel()));
  const change = (part: Partial<Channel>) => setDraft((d) => ({ ...d, ...part })), preview = useChannel(useDeferredValue(draft));
  const [clip, setClip] = useState<Blob>(), [playing, setPlaying] = useState(0), clipFile = useRef<HTMLInputElement>(null), opening = openingOf(draft), over = useCallback(() => setPlaying(0), []);
  useEffect(() => { void loadClip(id).then((b) => b && setClip((c) => c ?? b)); }, [id]);
  useAmbient();
  const pick = (o: Opening) => { change({ opening: o }); setPlaying(o === "clip" || o === "none" ? 0 : Date.now()); if (o === "clip" && !clip) clipFile.current?.click(); };
  const readClip = async (f?: File) => { if (!f) return; (await playsHere(f)) ? setClip(f) : notify(`This browser can't play ${f.name}. An MP4 with H.264 video works everywhere.`); };
  const save = async () => {
    const name = draft.name.trim(); if (!name) return notify("Give the channel a name first.");
    // Without a file there's nothing to play, so go back to what the channel had.
    const kept = opening === "clip" && !clip ? found?.opening : draft.opening;
    if (opening === "clip" && clip) try { await saveClip(draft.id, clip); } catch { return notify("This browser is out of storage, so the clip can't be kept."); }
    // Show off a changed opening straight away.
    if (opening === "clip" || !found || openingOf(found) !== opening) seen.delete(draft.id);
    saveChannel({ ...draft, opening: kept, name, wordmark: draft.wordmark.trim() || name }); go(`/channel/${draft.id}`);
  };
  const remove = () => { if (!confirm(`Delete ${draft.name}? Your library isn't touched.`)) return; settings.set({ channels: settings.get().channels.filter((c) => c.id !== draft.id) }); void saveClip(draft.id).catch(() => {}); go("/channels"); };
  return (
    <main className="page editor">
      <header className="page-head"><h1>{found ? "Edit channel" : "New channel"}</h1>
        <div className="actions">{found && <><button className="button quiet" onClick={remove}>Delete</button><button className="button quiet" onClick={() => download(`${draft.id}.foyer.json`, writePack([draft]))}>Export</button></>}<button className="button primary" onClick={() => void save()}>Save</button></div></header>
      <div className="inset columns">
        <aside>
          <ChannelTile channel={{ ...draft, wordmark: draft.wordmark || draft.name }} link={false} art={preview.data?.items.find((i) => i.art)?.art} count={preview.data ? `${preview.data.items.length} in your library` : "Matching…"} />
          {playing > 0 && <div className="opening sample" key={playing}><OpeningCanvas channel={draft} done={over} /></div>}
          {preview.data?.errors.map((e) => <p className="error" key={e}><Icon name="warn" size={15} />{e}</p>)}
        </aside>
        <div className="form">
          <label className="field"><span>Name</span><input value={draft.name} onChange={(e) => change({ name: e.target.value })} placeholder="Midnight movies" /></label>
          <label className="field"><span>Wordmark</span><input value={draft.wordmark} onChange={(e) => change({ wordmark: e.target.value })} placeholder={draft.name || "Same as the name"} /></label>
          <div className="field"><span>Lettering</span><div className="segments" role="group">{(["condensed", "wide", "rounded"] as Style[]).map((s) => <button key={s} aria-pressed={draft.style === s} onClick={() => change({ style: s })}><i className={`wordmark ${s}`}>{s[0]!.toUpperCase() + s.slice(1)}</i></button>)}</div></div>
          <div className="field"><span>Colours</span><div className="swatches"><label><input type="color" value={draft.accent} onChange={(e) => change({ accent: e.target.value })} />Accent</label><label><input type="color" value={draft.ink} onChange={(e) => change({ ink: e.target.value })} />Background</label></div></div>
          <div className="field"><span>Opening</span><div className="opening-field">
            <button className="chip" aria-haspopup="menu" onClick={(e) => openMenu(e, (Object.keys(openings) as Opening[]).flatMap((o) => [...(o === "clip" ? ["divider" as const] : []), { label: openings[o], checked: o === opening, act: () => pick(o) }]))}>{openings[opening]}<Icon name="down" size={14} /></button>
            {opening === "clip" ? <button className="chip" onClick={() => clipFile.current?.click()}>{clip ? "Change clip" : "Choose a clip"}</button> : opening !== "none" && <button className="chip" onClick={() => setPlaying(Date.now())}><Icon name="play" size={14} />Play</button>}
            <input ref={clipFile} type="file" hidden accept="video/*" onChange={(e) => { void readClip(e.target.files?.[0]); e.target.value = ""; }} />
            <small>{opening === "clip" ? "Your clip plays in full, with its sound. It stays in this browser and isn't part of exported channels." : "Plays the first time you enter the channel each visit."}</small>
          </div></div>
          <h2>What's on it</h2>
          <ul className="sources">{draft.sources.map((s, i) => <SourceRow key={i} source={s} channel={draft} remove={() => change({ sources: draft.sources.filter((_, n) => n !== i) })} />)}</ul>
          <AddSource add={(s) => setDraft((d) => ({ ...d, sources: [...d.sources, s] }))} />
        </div>
      </div>
    </main>
  );
}

const kinds: Record<Source["type"], string> = { list: "List", studio: "Studios", tmdb: "TMDB", radarr: "Radarr", collection: "Collection", file: "File" };
function SourceRow({ source, channel, remove }: { source: Source; channel: Channel; remove: () => void }) {
  const q = useChannel({ ...channel, sources: [source] }), needsKey = source.type === "tmdb" && !settings.use().tmdbKey;
  const count = needsKey ? "Needs a TMDB key in Settings" : !q.data ? "Checking…" : (q.data.errors[0] ?? `${q.data.items.length} in your library${q.data.missing.length ? `, ${q.data.missing.length} not` : ""}`);
  return <li><small>{source.type === "list" && locate(source.url)?.provider === "feed" ? "Feed" : kinds[source.type]}</small><div><b>{sourceLabel(source)}</b><span data-error={!!q.data?.errors.length}>{count}</span></div><button className="icon-button" aria-label={`Remove ${sourceLabel(source)}`} onClick={remove}><Icon name="close" size={16} /></button></li>;
}

function AddSource({ add }: { add: (s: Source) => void }) {
  const server = useServer(), sections = useSections(), { index } = useLibrary(), keys = settings.use(), file = useRef<HTMLInputElement>(null);
  const [address, setAddress] = useState(""), [studio, setStudio] = useState(""), at = locate(address);
  const studios = useMemo(() => [...new Set(index.items.flatMap((i) => i.studio ?? []))].sort((a, b) => a.localeCompare(b)), [index]);
  const collections = useQuery({ queryKey: ["all-collections", server.id, sections.map((s) => s.key)], queryFn: async () => (await Promise.all(sections.map((s) => server.personal?.collections(s.key) ?? []))).flat(), enabled: !!sections.length }).data ?? [];
  const fromRadarr = async (e: MouseEvent<HTMLElement>) => {
    const spot = { ...e, currentTarget: e.currentTarget, preventDefault() {}, stopPropagation() {} } as MouseEvent<HTMLElement>;
    try { const lists = await radarrLists(keys); lists.length ? openMenu(spot, lists.map((l) => ({ label: l.name, act: () => add({ type: "radarr", listID: l.id, name: l.name }) }))) : notify("Radarr has no import lists set up."); } catch (e) { report(e); }
  };
  const read = async (f?: File) => { if (!f) return; const entries = parseList(await f.text()); if (entries.length) { add({ type: "file", name: f.name, entries }); setAddress(""); } else notify("No titles found in that file."); };
  return (
    <div className="add">
      <form onSubmit={(e) => { e.preventDefault(); if (at?.fetch) { add({ type: "list", url: at.provider === "imdb" ? at.fetch : address.trim() }); setAddress(""); } }}>
        <Icon name="link" size={18} /><input value={address} onChange={(e) => setAddress(e.target.value)} placeholder="Paste a list link or RSS feed" aria-label="List address" spellCheck={false} /><button className="button quiet" disabled={!at?.fetch}>Add</button>
      </form>
      <small>{at?.help ?? (at?.provider === "trakt" && !keys.traktClientID ? <>Trakt lists need a client ID in <Link to="/settings">Settings</Link>.</> : at?.provider === "tmdb" && !keys.tmdbKey ? <>TMDB lists need a key in <Link to="/settings">Settings</Link>.</> : "Public IMDb lists and watchlists via Watcharr, MDBList, Trakt, TMDB, Letterboxd diaries, Plex watchlist feeds and other JSON or RSS lists.")}</small>
      {at?.exportPage && <div className="more-sources"><a className="chip" href={at.exportPage} target="_blank" rel="noreferrer">Open the list</a><button className="chip" onClick={() => file.current?.click()}>Import the file</button></div>}
      <form onSubmit={(e) => { e.preventDefault(); if (studio.trim()) { add({ type: "studio", names: studio.split(",").map((s) => s.trim()).filter(Boolean) }); setStudio(""); } }}>
        <Icon name="library" size={18} /><input value={studio} onChange={(e) => setStudio(e.target.value)} list="studios" placeholder="Add a studio or network" aria-label="Studio" /><datalist id="studios">{studios.map((s) => <option key={s} value={s} />)}</datalist><button className="button quiet" disabled={!studio.trim()}>Add</button>
      </form>
      <div className="more-sources">
        {collections.length > 0 && <button className="chip" onClick={(e) => openMenu(e, collections.map((c) => ({ label: c.title, act: () => add({ type: "collection", ratingKey: c.ratingKey, title: c.title }) })))}>Plex collection<Icon name="down" size={14} /></button>}
        <button className="chip" onClick={(e) => openMenu(e, [{ heading: "Whole catalogue, from TMDB" }, ...services.map(([provider, label]) => ({ label, act: () => add({ type: "tmdb", provider }) }))])}>Streaming service<Icon name="down" size={14} /></button>
        <button className="chip" onClick={(e) => void fromRadarr(e)}>Radarr list<Icon name="down" size={14} /></button>
        <button className="chip" onClick={() => file.current?.click()}>File</button><input ref={file} type="file" hidden accept=".json,.csv,.txt,.xml,.rss,.atom" onChange={(e) => { void read(e.target.files?.[0]).catch(report); e.target.value = ""; }} />
      </div>
    </div>
  );
}
