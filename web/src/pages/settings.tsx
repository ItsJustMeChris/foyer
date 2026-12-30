import { type ReactNode, useRef } from "react";
import { expireLists, presets, readPack, writePack } from "../lists/channels.ts";
import { preferences } from "../lists/copies.ts";
import { qualities } from "../player/source.ts";
import { userName } from "../plex/types.ts";
import { connect, openUsers, queries, session, signOut } from "../state/session.ts";
import { type Settings, settings } from "../state/settings.ts";
import { notify, report } from "../state/store.ts";
import { useAmbient } from "../ui/ambient.tsx";
import { Icon } from "../ui/icons.tsx";
import { openMenu } from "../ui/menu.tsx";
import { download } from "./channel-editor.tsx";

const Row = ({ title, detail, children }: { title: string; detail?: ReactNode; children?: ReactNode }) => <div className="row"><div><b>{title}</b>{detail && <span>{detail}</span>}</div>{children}</div>;
const Toggle = ({ name, title, detail }: { name: "intros" | "useIntroDB" | "autoplay" | "mergeCopies"; title: string; detail: string }) => { const on = settings.use()[name]; return <Row title={title} detail={detail}><button role="switch" aria-checked={on} aria-label={title} className="switch" onClick={() => settings.set({ [name]: !on })}><i /></button></Row>; };
const Key = ({ name, title, detail, secret = true, placeholder }: { name: "traktClientID" | "tmdbKey" | "radarrURL" | "radarrKey" | "region"; title: string; detail?: ReactNode; secret?: boolean; placeholder?: string }) => (
  <Row title={title} detail={detail}><input aria-label={title} type={secret ? "password" : "text"} defaultValue={settings.get()[name]} placeholder={placeholder} autoComplete="off" data-1p-ignore spellCheck={false} onBlur={(e) => { const v = e.target.value.trim(); if (v !== settings.get()[name]) settings.set({ [name]: name === "region" ? v.toUpperCase().slice(0, 2) : v } as Partial<Settings>); }} /></Row>
);

export function SettingsPage() {
  const s = settings.use(), { user, servers, server } = session.use(), file = useRef<HTMLInputElement>(null);
  useAmbient();
  const move = (i: number, by: number) => { const all = [...s.channels], [c] = all.splice(i, 1); all.splice(i + by, 0, c!); settings.set({ channels: all }); };
  const importPack = async (f?: File) => { if (!f) return; const pack = readPack(await f.text()), ids = new Set(pack.map((c) => c.id)); settings.set({ channels: [...settings.get().channels.filter((c) => !ids.has(c.id)), ...pack] }); notify(`Imported ${pack.length} channel${pack.length === 1 ? "" : "s"}.`); };
  const restore = () => { const have = new Set(s.channels.map((c) => c.id)), add = presets.filter((p) => !have.has(p.id)); settings.set({ channels: [...s.channels, ...add] }); notify(add.length ? `Added ${add.length} back.` : "All the built-in channels are already here."); };
  return (
    <main className="page settings"><header className="page-head"><h1>Settings</h1></header>
      <div className="inset">
        <section><h2>Account</h2>
          <Row title={userName(user)} detail={server?.personal ? "Signed in through Plex" : "Connected device"}><div className="actions">{server?.personal && <button className="button quiet" onClick={() => void openUsers().catch(report)}>Switch user</button>}<button className="button quiet" onClick={signOut}>Sign out</button></div></Row>
          <Row title={server?.name ?? "Server"} detail={server?.local ? "On your network" : "Connected remotely"}>{servers.length > 1 && <button className="chip" onClick={(e) => openMenu(e, servers.map((x) => ({ label: x.name, checked: x.clientIdentifier === server?.id, act: () => void connect(x.clientIdentifier) })))}>Change<Icon name="down" size={14} /></button>}</Row>
        </section>
        {server?.personal && <section><h2>Copies</h2>
          <Toggle name="mergeCopies" title="Show each title once" detail="When a film or series is in several libraries, show one poster. You can still pick another copy on its page or in the player." />
          {s.mergeCopies && <Row title="Play first"><button className="chip" onClick={(e) => openMenu(e, preferences.map((p) => ({ label: p.label, checked: p.id === s.prefer, act: () => settings.set({ prefer: p.id }) })))}>{preferences.find((p) => p.id === s.prefer)?.label}<Icon name="down" size={14} /></button></Row>}
        </section>}
        <section><h2>Playback</h2>
          {server?.personal && <Row title="Quality" detail="Original plays the file as it is whenever this browser can. Otherwise Plex repackages or converts it."><button className="chip" onClick={(e) => openMenu(e, qualities.map((q) => ({ label: q.label, checked: q.id === s.quality, act: () => settings.set({ quality: q.id }) })))}>{qualities.find((q) => q.id === s.quality)?.label}<Icon name="down" size={14} /></button></Row>}
          <Row title="Subtitle size"><input type="range" aria-label="Subtitle size" min={0.7} max={1.8} step={0.1} value={s.subtitleScale} onChange={(e) => settings.set({ subtitleScale: Number(e.target.value) })} /></Row>
          <Toggle name="autoplay" title="Play the next episode" detail="Counts down when the credits start." />
          <Toggle name="useIntroDB" title="Find missing intros with TheIntroDB" detail="Shows Skip Intro when a match is found. Sends the film or series ID, episode numbers and runtime to TheIntroDB." />
        </section>
        {server?.personal && <><section><h2>Channels</h2>
          <Toggle name="intros" title="Play channel openings" detail="The first time you enter a channel each visit." />
          <ul className="order">{s.channels.map((c, i) => <li key={c.id} style={{ "--accent": c.accent } as React.CSSProperties}><i /><b>{c.name}</b><button className="icon-button" aria-label={`Move ${c.name} up`} disabled={!i} onClick={() => move(i, -1)}><Icon name="up" size={16} /></button><button className="icon-button" aria-label={`Move ${c.name} down`} disabled={i === s.channels.length - 1} onClick={() => move(i, 1)}><Icon name="down" size={16} /></button></li>)}</ul>
          <div className="actions wrap"><button className="button quiet" onClick={() => file.current?.click()}>Import channels</button><button className="button quiet" onClick={() => download("channels.foyer.json", writePack(s.channels))}>Export channels</button><button className="button quiet" onClick={restore}>Restore built-in channels</button>
            <button className="button quiet" onClick={() => { expireLists(); void queries.invalidateQueries({ queryKey: ["channel"] }); notify("Fetching the lists again."); }}>Refresh lists</button><input ref={file} type="file" hidden accept=".json" onChange={(e) => { void importPack(e.target.files?.[0]).catch(report); e.target.value = ""; }} /></div>
        </section>
        <section><h2>List keys</h2><p className="note">All optional. MDBList lists work without a key. Keys stay in this browser and are only sent to the service they belong to.</p>
          <Key name="tmdbKey" title="TMDB key" detail="Adds each service's whole catalogue, not just its popular titles." /><Key name="region" title="Country" detail="Two letters. Streaming catalogues differ by country." secret={false} placeholder="US" />
          <Key name="traktClientID" title="Trakt client ID" detail="For Trakt lists and watchlists." /><Key name="radarrURL" title="Radarr address" detail="Uses the import lists you already set up." secret={false} placeholder="http://192.168.1.10:7878" /><Key name="radarrKey" title="Radarr API key" />
        </section></>}
      </div>
    </main>
  );
}
