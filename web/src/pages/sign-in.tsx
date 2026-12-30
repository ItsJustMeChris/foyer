import { Link } from "react-router";
import { useEffect, useRef, useState } from "react";
import { kinoRequest } from "../providers/kino.ts";
import { providers } from "../providers/provider.ts";
import { plexTV } from "../plex/api.ts";
import { type User, userName } from "../plex/types.ts";
import { connectKino, chooseUser, connect, finishSignIn, openDemo, session, signOut } from "../state/session.ts";
import { Icon } from "../ui/icons.tsx";

/** Everything before the library: signing in, choosing a user, connecting. */
export function SignIn() {
  const { phase, error, users } = session.use();
  return (
    <main className="sign-in">
      <p className="marquee">Foyer</p>
      {phase === "signedOut" && <Approve />}
      {phase === "users" && <Users users={users} />}
      {(phase === "connecting" || phase === "loading") && <p className="status" role="status">{phase === "connecting" ? "Finding your server" : ""}</p>}
      {phase === "failed" && <div className="panel"><p>{error}</p><div className="actions"><button className="button primary" onClick={() => void connect()}>Try again</button><button className="button quiet" onClick={signOut}>Sign out</button></div></div>}
    </main>
  );
}

function Approve() {
  const [state, setState] = useState<{ url?: string; code?: string; error?: string; busy?: "kino" | "plex" }>({}), stop = useRef<AbortController>(undefined);
  useEffect(() => () => stop.current?.abort(), []);
  const startKino = async () => {
    stop.current?.abort();
    const control = (stop.current = new AbortController()), { signal } = control;
    setState({ busy: "kino" });
    try {
      const device = await kinoRequest<{ code: string; url: string; interval: number }>("device", {}, signal);
      setState({ url: device.url, code: device.code });
      let wait = device.interval;
      while (!signal.aborted) {
        await new Promise((done) => setTimeout(done, wait * 1000));
        if (signal.aborted) return;
        const result = await kinoRequest<{ ready?: boolean; interval: number }>("poll", {}, signal);
        if (signal.aborted) return;
        if (result.ready) return connectKino();
        wait = result.interval;
      }
    } catch (e) { if (!signal.aborted) setState({ error: (e as Error).message }); }
  };
  const start = async () => {
    stop.current?.abort();
    setState({ busy: "plex" });
    const control = (stop.current = new AbortController()), popup = open("about:blank", "_blank", "width=600,height=760"); // Opened now, during the click, or the browser blocks it.
    try {
      const pin = await plexTV.createPin(), url = plexTV.authURL(pin);
      if (control.signal.aborted) { popup?.close(); return; }
      setState({ url });
      if (popup) { popup.opener = null; popup.location.href = url; }
      await finishSignIn(pin, control.signal);
      popup?.close();
    } catch (e) { popup?.close(); if (!control.signal.aborted) setState({ error: (e as Error).message }); }
  };
  return (
    <div className="panel">
      <p>Your films, series and live TV.</p>
      {state.code ? <>
        <strong className="device-code">{state.code}</strong>
        <p>Enter this code on Kino.watch to approve Foyer.</p>
        <div className="actions"><a className="button primary" href={state.url} target="_blank" rel="noreferrer">Open Kino.watch</a>
          <button className="button quiet" onClick={() => { stop.current?.abort(); setState({}); void kinoRequest("logout").catch(() => {}); }}>Cancel</button></div>
      </> : <>
        <div className="actions wrap">
          <button className="button primary" disabled={!!state.busy} onClick={() => void start()}>{state.busy === "plex" ? "Connecting…" : state.url ? "Open Plex again" : "Sign in with Plex"}</button>
          <button className="button quiet" disabled={!!state.busy} onClick={() => void startKino()}>{state.busy === "kino" ? "Connecting…" : "Sign in with Kino.watch"}</button>
          <Link className="button quiet" to="/live"><Icon name="antenna" />Live TV</Link>
        </div>
        <small>{Object.values(providers).filter((p) => !p.available).map((p) => p.name).join(" and ")} coming soon</small>
        {import.meta.env.DEV && <button className="button quiet" onClick={openDemo}>Open the demo library</button>}
      </>}
      {state.url && !state.code && <small>Waiting for you to approve Foyer on plex.tv. No window? <a href={state.url} target="_blank" rel="noreferrer">Open the page yourself</a>.</small>}
      {state.error && <small role="alert">{state.error}</small>}
    </div>
  );
}

function Users({ users }: { users: User[] }) {
  const [asking, ask] = useState<User>(), [error, setError] = useState(""), [busy, setBusy] = useState(false);
  const choose = async (user: User, pin?: string) => { setBusy(true); setError(""); try { await chooseUser(user, pin); } catch (e) { setError((e as Error).message); } finally { setBusy(false); } };
  return (
    <div className="panel users">
      <h1>Who's watching?</h1>
      <ul>{users.map((u) => <li key={u.uuid}><button disabled={busy} aria-pressed={asking === u} onClick={() => (u.protected ? ask(u) : void choose(u))}>{u.thumb ? <img src={u.thumb} alt="" /> : <span>{userName(u)[0]}</span>}<b>{userName(u)}</b>{u.protected && <small>PIN</small>}</button></li>)}</ul>
      {asking && <form onSubmit={(e) => { e.preventDefault(); void choose(asking, String(new FormData(e.currentTarget).get("pin"))); }}>
        <label>PIN for {userName(asking)}<input key={asking.uuid} name="pin" type="password" inputMode="numeric" maxLength={4} autoComplete="off" autoFocus required /></label><button className="button primary" disabled={busy}>Continue<Icon name="right" size={16} /></button></form>}
      {error && <small role="alert">{error}</small>}
    </div>
  );
}
