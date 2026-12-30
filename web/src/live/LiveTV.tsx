import { useQuery, useQueryClient } from "@tanstack/react-query";
import { useEffect, useRef, useState } from "react";
import { useNavigate, useSearchParams } from "react-router";
import { notify } from "../state/store.ts";
import { Icon } from "../ui/icons.tsx";
import { Loading } from "../ui/cards.tsx";
import { request, type Source, type Status } from "./api.ts";
import { Stations } from "./Stations.tsx";
import { LivePlayer } from "./LivePlayer.tsx";
import "./live.css";

export default function LiveTV() {
  const client = useQueryClient();
  const [params, setParams] = useSearchParams(), watch = params.get("watch");
  const [editing, edit] = useState(false), [revision, reset] = useState(0);
  const session = useQuery({ queryKey: ["iptv-session"], queryFn: ({signal}) => request<Status>("session", undefined, signal),
    staleTime: 0, refetchOnWindowFocus: true, retry: false });
  const source = session.data?.source;
  const [testing, demo] = useState(false);
  async function runDemo(varied = false) {
    demo(true);
    try {
      apply(await request<Status>("session", {kind:"xtream", name:varied ? "Regional TV" : "Demo TV", url:varied ? "http://127.0.0.1:32504" : "http://127.0.0.1:32500", username:"demo", password:"demo"}));
    } catch { notify("Start the local IPTV demo and enable LAN access on the development server."); }
    finally { demo(false); }
  }
  function apply(status: Status) {
    client.removeQueries({queryKey: ["live"]});
    client.setQueryData(["iptv-session"], status);
    if (watch) setParams({}, {replace: true});
    reset(n => n + 1);
    edit(false);
  }
  useEffect(() => {
    const expired = () => { notify("Reconnect your Live TV source to continue."); void session.refetch(); };
    window.addEventListener("foyer:live-expired", expired);
    return () => window.removeEventListener("foyer:live-expired", expired);
  }, [session.refetch]);
  if (session.isPending) return <Loading />;
  if (session.isError) return <div className="empty-state"><p>{session.error.message}</p><button className="button quiet" onClick={() => void session.refetch()}>Retry</button></div>;
  return <>
    {source ? <Television key={source.id + revision} source={source} edit={() => edit(true)} /> :
      <main className="live-intro"><div><h1>Live TV</h1>
        <p>Watch your stations in Foyer. Connect an Xtream Codes account or add an M3U playlist.</p>
        <div className="actions wrap">
          <button className="button primary" disabled={testing} onClick={() => edit(true)}><Icon name="plus" />Add IPTV source</button>
          {import.meta.env.DEV && import.meta.env.VITE_IPTV_DEMO === "1" &&
            <button className="button quiet" disabled={testing} onClick={() => void runDemo(params.has("varied"))}>{testing ? "Loading demo…" : params.has("varied") ? "Explore 932 groups" : "Try 30,000 stations"}</button>}
        </div>
      </div></main>}
    {editing && <Sources source={source} close={() => edit(false)} apply={apply} />}
  </>;
}

function Sources({ source, close, apply }: {source?: Source | null; close: () => void; apply: (s: Status) => void}) {
  const dialog = useRef<HTMLDialogElement>(null), controller = useRef<AbortController>(undefined);
  const [kind, setKind] = useState<Source["kind"]>("xtream"), [change, replace] = useState(!source);
  const [usesHttp, setUsesHttp] = useState(false);
  const [busy, setBusy] = useState(""), [error, setError] = useState(""), [confirm, ask] = useState(false);
  useEffect(() => {
    const node = dialog.current!;
    node.showModal();
    return () => { controller.current?.abort(); node.close(); };
  }, []);
  const xtream = kind === "xtream";
  async function update(action: "connect" | "refresh" | "disconnect", fields?: object) {
    if (busy) return;
    const control = controller.current = new AbortController();
    setBusy(action); setError("");
    try {
      if (action === "disconnect") {
        await request("session", undefined, control.signal, "DELETE");
        apply({source: null});
        return;
      }
      const result = await request<Status>(action === "connect" ? "session" : "refresh", fields ?? {}, control.signal);
      if (!result.source) throw new Error("The provider returned no stations.");
      apply(result);
      if (action === "refresh") notify("Station list refreshed.");
    } catch (e) { if (!control.signal.aborted) setError((e as Error).message); }
    finally { setBusy(""); }
  }
  return <dialog ref={dialog} className="dialog live-source" aria-labelledby="live-source-title" onCancel={close}>
    <header><Icon name="antenna" size={24}/><h2 id="live-source-title">{change ? (source ? "Replace IPTV source" : "Add IPTV source") : "Live TV source"}</h2>
      <button className="icon-button" aria-label="Close" onClick={close}><Icon name="close" /></button></header>
    {change ? <form autoComplete="off" onSubmit={e => {
      e.preventDefault();
      const fields = Object.fromEntries(new FormData(e.currentTarget));
      void update("connect", {kind, ...fields});
    }}>
      <fieldset disabled={!!busy} onInput={e => {
        const urls = e.currentTarget.querySelectorAll<HTMLInputElement>('input[type="url"]');
        setUsesHttp(Array.from(urls).some(input => /^http:/i.test(input.value.trim())));
      }}>
        <div className="segments">{(["xtream","m3u"] as const).map(k => <button key={k} type="button" aria-pressed={kind === k}
          onClick={() => { if (kind !== k) setUsesHttp(false); setKind(k); setError(""); }}>{k === "xtream" ? "Xtream Codes" : "M3U playlist"}</button>)}</div>
        <label>Name<input name="name" defaultValue={source?.name || "Home TV"} required maxLength={64} /></label>
        <label key={kind}>{xtream ? "Server URL" : "Playlist URL"}<input name="url" required type="url" inputMode="url" spellCheck={false}
          autoCapitalize="none" placeholder={xtream ? "https://tv.example:8080" : "https://tv.example/playlist.m3u"} /></label>
        {xtream ? <>
          <label>Username<input name="username" autoCapitalize="none" spellCheck={false} required /></label>
          <label>Password<input name="password" type="password" autoComplete="off" required /></label>
        </> : <label>Guide URL · XMLTV (optional)<input name="guideUrl" type="url" inputMode="url" autoCapitalize="none" spellCheck={false} placeholder="https://tv.example/guide.xml" /></label>}
      </fieldset>
      <p>Use HTTPS to reach your trusted Foyer server remotely. It keeps your source in memory for this session. Provider URLs can use HTTP or HTTPS.</p>
      {usesHttp && <p role="alert">Foyer will contact this provider over HTTP. Any credentials sent to an HTTP address travel unencrypted, even when you open Foyer over HTTPS.</p>}
      {source && <p>Your current source stays connected until the new one is ready.</p>}
      {error && <p role="alert">{error}</p>}
      <div className="actions">
        <button type="button" className="button quiet" onClick={close}>Cancel</button>
        <button type="submit" disabled={!!busy} className="button primary">{busy ? "Loading stations…" : source ? "Replace source" : "Connect"}</button>
      </div>
    </form> : source && <section>
      <strong>{source.name}</strong>
      <p>{source.kind === "xtream" ? "Xtream Codes" : "M3U playlist"} · {source.count.toLocaleString()} stations · {source.groups.length} groups</p>
      <div className="actions wrap">
        <button className="button primary" disabled={!!busy} onClick={() => void update("refresh")}><Icon name="refresh" size={18}/>{busy === "refresh" ? "Refreshing…" : "Refresh"}</button>
        <button className="button quiet" disabled={!!busy} onClick={() => { setError(""); replace(true); }}>Replace source</button>
      </div>
      {error && <p role="alert">{error}</p>}
      {confirm ? <><p>Disconnect Live TV on this browser? You’ll need to enter your source again.</p>
        <div className="actions"><button className="button quiet" onClick={() => ask(false)}>Cancel</button>
          <button className="button quiet" disabled={!!busy} onClick={() => void update("disconnect")}>Disconnect now</button></div></>
        : <button className="live-disconnect" disabled={!!busy} onClick={() => ask(true)}>Disconnect</button>}
    </section>}
  </dialog>;
}

function Television({ source, edit }: {source: Source; edit: () => void}) {
  const [params, setParams] = useSearchParams(), watch = params.get("watch"), navigate = useNavigate();
  const fromHere = useRef(false);
  const storageKey = "foyer.live.favourites." + source.id;
  const [stars, favourite] = useState<Set<string>>(() => {
    try { return new Set(JSON.parse(localStorage.getItem(storageKey) || "[]")); }
    catch { return new Set(); }
  });
  function toggle(id: string) {
    const next = new Set(stars);
    if (next.has(id)) next.delete(id); else next.add(id);
    favourite(next);
    try { localStorage.setItem(storageKey, JSON.stringify([...next])); }
    catch { notify("Couldn’t save favourites in this browser."); }
  }
  const [now, tick] = useState(() => Date.now() / 1000);
  useEffect(() => {
    const id = setInterval(() => tick(Date.now() / 1000), 15_000);
    return () => clearInterval(id);
  }, []);
  function play(id: string) {
    if (!watch) fromHere.current = true;
    setParams({watch: id}, {replace: !!watch});
  }
  function back() {
    if (fromHere.current) void navigate(-1); else setParams({}, {replace: true});
  }
  const props = {source, stars, toggle, play, now};
  return <>
    <Stations {...props} edit={edit} paused={!!watch} />
    {watch && <LivePlayer {...props} id={watch} back={back} />}
  </>;
}
