import { useQuery } from "@tanstack/react-query";
import { type CSSProperties, type PointerEvent, type RefObject, useCallback, useEffect, useMemo, useRef, useState } from "react";
import { useNavigate, useParams, useSearchParams } from "react-router";
import type { MediaProvider } from "../providers/provider.ts";
import { displayTitle, type Item, mediaSummary, runtime, still, type Stream, streamLabel, subtitle } from "../plex/types.ts";
import { type Copy, copyDetail, copyName } from "../lists/copies.ts";
import { findCopies, refresh, useLibrary } from "../state/library.tsx";
import { useServer } from "../state/session.ts";
import { settings } from "../state/settings.ts";
import { notify } from "../state/store.ts";
import { Failure, Loading, Picture } from "../ui/cards.tsx";
import { Icon, type IconName } from "../ui/icons.tsx";
import { closeMenu, openMenu } from "../ui/menu.tsx";
import { activeMarker, fetchIntros, hasIntro, introURL } from "./introdb.ts";
import { attach, canRemux, localMethod, plexMethod, type Cue, firstMethod, isText, type Method, methodName, qualities, type Quality, type Request, streams } from "./source.ts";
import "../styles/player.css";

export default function Player() {
  const { key = "" } = useParams(), [params] = useSearchParams(), { index, ready } = useLibrary(), server = useServer(), stage = useRef<HTMLDivElement>(null), go = useNavigate();
  // The title that was asked for, and every file of it. The preferred copy plays unless one was picked.
  const q = useQuery({ queryKey: ["playing", server.id, key, index.merging ?? ""], enabled: ready, staleTime: Infinity, gcTime: 0, refetchOnWindowFocus: false, queryFn: async () => { const item = await server.item(key); return { item, copies: item.type === "clip" ? [] : await findCopies(server, index, item) }; } });
  const item = q.data?.item, copy = q.data?.copies.find((c) => c.id === params.get("copy")) ?? q.data?.copies[0], playing = copy?.item ?? item;
  const leave = useCallback(() => { if (document.fullscreenElement) void document.exitFullscreen(); history.state?.idx > 0 ? go(-1) : go(`/item/${key}`, { replace: true }); }, [go, key]);
  return (
    <div className="player" ref={stage}>
      {q.isPending ? <Loading /> : q.isError ? <Failure error={q.error} retry={() => void q.refetch()} /> : playing?.Media?.[copy?.version ?? 0]?.Part?.[0] ? <Screen key={`${key}-${copy?.id}`} item={playing} asked={item!} version={copy?.version ?? 0} copies={q.data.copies} server={server} stage={stage} leave={leave} /> : <Failure error={new Error(`The server has no playable file for “${item?.title}”.`)} retry={leave} />}
    </div>
  );
}

const clock = (s: number) => { const t = Math.max(0, Math.floor(s)), h = Math.floor(t / 3600), m = Math.floor(t / 60) % 60; return `${h ? `${h}:${String(m).padStart(2, "0")}` : m}:${String(t % 60).padStart(2, "0")}`; };
interface Plan { method: Method; quality: Quality; audio?: number; burn: boolean; start: number; session: string }
const newSession = () => Array.from(crypto.getRandomValues(new Uint8Array(12)), (b) => b.toString(36)).join("");

function useIntros(server: MediaProvider, item: Item, duration: number | undefined, enabled: boolean) {
  const { index } = useLibrary(), key = item.grandparentRatingKey;
  const known = enabled ? introURL(item, key ? index.get(key) : undefined, duration) : undefined;
  const lookup = enabled && !known && !hasIntro(item) && !!server.personal && item.type === "episode" &&
    !!key && item.parentIndex != null && item.index != null;
  const series = useQuery({
    queryKey: ["introdb", "series", server.id, key], enabled: lookup,
    queryFn: () => server.item(key!), staleTime: 6 * 3600_000, retry: false,
  });
  const url = known ?? (lookup ? introURL(item, series.data, duration) : undefined);
  const result = useQuery({
    queryKey: ["introdb", url], enabled: !!url, retry: false,
    queryFn: ({ signal }) => fetchIntros(url!, signal),
    staleTime: (q) => q.state.data?.length ? 6 * 3600_000 : 600_000,
  });
  return url ? result.data ?? [] : [];
}

function Screen({ item, asked, version, copies, server, stage, leave }: { item: Item; /** What was asked for, which may be a copy in another library. */ asked: Item; version: number; copies: Copy[]; server: MediaProvider; stage: RefObject<HTMLDivElement | null>; leave: () => void }) {
  const [params] = useSearchParams(), go = useNavigate(), video = useRef<HTMLVideoElement>(null), prefs = settings.use();
  const media = item.Media![version]!, part = media.Part![0]!, audios = streams(part, 2), subs = streams(part, 3);
  const [audio, setAudio] = useState(() => audios.find((s) => s.selected) ?? audios[0]), [sub, setSub] = useState(() => subs.find((s) => s.selected)), lastSub = useRef(sub ?? subs[0]);
  const [plan, setPlan] = useState<Plan>(() => { const burn = !!sub && !isText(sub); return { method: server.transcode ? firstMethod(media, part, prefs.quality, audio, burn) : part.container === "hls" ? "hls" : "direct", quality: prefs.quality, audio: audio?.id, burn, start: params.has("start") ? Number(params.get("start")) || 0 : (item.viewOffset ?? 0) / 1000, session: newSession() }; });
  const [time, setTime] = useState(plan.start), [length, setLength] = useState((item.duration ?? 0) / 1000), [paused, setPaused] = useState(false), [waiting, setWaiting] = useState(true), [error, setError] = useState<string>();
  const [localAudio, describeAudio] = useState("");
  const [cues, setCues] = useState<Cue[]>([]), [awake, setAwake] = useState(true), [stats, setStats] = useState(false), [speed, setSpeed] = useState(1), [full, setFull] = useState(false), [stay, setStay] = useState(false);
  const playlist = params.get("playlist"), next = useQuery({ queryKey: ["next", server.id, item.ratingKey, playlist], queryFn: async () => { if (!playlist || !server.personal) return (await server.next(asked)) ?? null; const all = await server.personal.playlistItems(playlist); return all[all.findIndex((i) => i.ratingKey === asked.ratingKey) + 1] ?? null; } }).data;
  const request = useMemo((): Request => ({ item, media: version, quality: plan.quality, method: plan.method, burn: plan.burn, session: plan.session }), [item, version, plan]);

  // ---- Loading ----
  const lastPosition = useRef(plan.start);
  const again = useCallback((change: Partial<Plan>) => setPlan((p) => { const v = video.current; return { ...p, start: v?.currentTime || p.start, ...change, session: newSession() }; }), []);
  useEffect(() => {
    const v = video.current!; let off: (() => void) | undefined, gone = false;
    setWaiting(true); setError(undefined); describeAudio("");
    let rejected = false;
    const failed = (why: string) => {
      if (gone || rejected) return;
      rejected = true;
      if (plan.method === "direct" && !plan.burn && canRemux(media, part)) {
        again({ method:"browser", start:v.currentTime || plan.start });
      } else if (plan.method === "repackage" && server.transcode) {
        again({method:"convert", start:v.currentTime || plan.start});
      } else { setWaiting(false); setError(why); }
    };
    void (async () => {
      try {
        // The server converts whichever tracks are selected on the file, so set those first.
        if (!localMethod(plan.method)) await server.transcode?.selectStreams(part.id, plan.audio, plan.burn ? sub?.id : 0).catch(() => {});
        const url = await server.source(request);
        if (gone) return;
        if (plan.method === "browser") {
          const {attachBrowserStream} = await import("./browser-stream.ts");
          if (gone) return;
          const selected = Math.max(0, audios.findIndex(a => a.id === plan.audio));
          off = attachBrowserStream(v, url, plan.start, selected, failed, describeAudio);
        } else {
          const let_go = await attach(v, url, plan.method, plan.start, failed);
          if (gone) return let_go();
          off = let_go;
        }
        await v.play().catch((e: Error) => { if (e.name === "NotAllowedError") setWaiting(false); });
      } catch (e) { failed((e as Error).message); }
    })();
    return () => { gone = true; lastPosition.current = v.currentTime || plan.start; off?.(); if (!localMethod(plan.method)) void server.transcode?.stop(plan.session).catch(() => {}); };
  }, [plan]);

  useEffect(() => {
    setCues([]);
    const transcode = server.transcode;
    if (!sub || plan.burn || !transcode) return;
    const stop = new AbortController();
    void (async () => {
      if (!sub.key) await server.transcode?.selectStreams(part.id, undefined, sub.id).catch(() => {});
      await transcode.cues(sub, request, setCues, stop.signal);
    })().catch((e: Error) => {
      if (stop.signal.aborted) return;
      // Couldn't get them as text: have the server draw them into the picture instead.
      if (sub.key) notify(e.message); else again({ burn: true, method: "convert" });
    });
    return () => stop.abort();
  }, [sub, plan]);

  // ---- Telling the server ----
  const report = useCallback((state: "playing" | "paused" | "buffering" | "stopped", keepalive = false) => {
    const v = video.current, at = Math.round((v?.currentTime || lastPosition.current || plan.start) * 1000);
    return server.report(item, state, at, plan.session, keepalive).catch(() => {});
  }, [server, item, plan]);
  const latest = useRef(report); latest.current = report;
  useEffect(() => { void latest.current(paused ? "paused" : "playing"); const timer = setInterval(() => void latest.current(video.current?.paused ? "paused" : "playing"), 10_000); return () => clearInterval(timer); }, [paused]);
  useEffect(() => {
    const v = video.current!, bye = () => void latest.current("stopped", true);
    addEventListener("pagehide", bye);
    // The video is about to go, so remember where it was.
    return () => { removeEventListener("pagehide", bye); const at = v.currentTime || lastPosition.current; void latest.current("stopped", true).then(() => { if (at) void refresh(); }); };
  }, []);

  // ---- Transport ----
  const seek = useCallback((to: number) => { const v = video.current!; const t = Math.max(0, Math.min(to, (v.duration || length) - 0.5)); v.currentTime = t; setTime(t); setStay(false); }, [length]);
  const toggle = useCallback(() => { const v = video.current!; v.paused ? void v.play().catch(() => {}) : v.pause(); }, []);
  const skip = useCallback((by: number) => seek((video.current?.currentTime ?? 0) + by), [seek]);
  const playNext = useCallback(() => { if (next) go(`/play/${next.ratingKey}?start=${next.viewOffset ? next.viewOffset / 1000 : 0}${playlist ? `&playlist=${encodeURIComponent(playlist)}` : ""}`, { replace: true }); }, [next, go, playlist]);
  const chooseSub = (s?: Stream) => { setSub(s); if (s) lastSub.current = s; const burn = !!s && !isText(s); if (burn || plan.burn) again({ burn, method: firstMethod(media, part, plan.quality, audio, burn) }); };
  const chooseAudio = (s: Stream) => { setAudio(s); again({ audio: s.id, method: firstMethod(media, part, plan.quality, s, plan.burn) }); };
  const chooseQuality = (quality: Quality) => { settings.set({ quality }); again({ quality, method: firstMethod(media, part, quality, audio, plan.burn) }); };
  const chooseCopy = (c: Copy) => go(`/play/${asked.ratingKey}?${new URLSearchParams({ copy: c.id, start: String(video.current?.currentTime ?? 0), ...(playlist && { playlist }) })}`, { replace: true });
  const chooseSpeed = (s: number) => { video.current!.playbackRate = s; setSpeed(s); };
  const fullscreen = useCallback(async () => {
    try {
      if (document.fullscreenElement) return await document.exitFullscreen();
      const v = video.current as HTMLVideoElement & { webkitEnterFullscreen?: () => void };
      if (stage.current?.requestFullscreen) await stage.current.requestFullscreen();
      else if (v.webkitEnterFullscreen) v.webkitEnterFullscreen();
      else notify("This browser doesn’t support full screen.");
    } catch { notify("Couldn’t change full screen for this video."); }
  }, [stage]);
  const [pinned, setPinned] = useState(false);
  const pin = useCallback(async () => {
    try {
      if (document.pictureInPictureElement) await document.exitPictureInPicture();
      else if (video.current && document.pictureInPictureEnabled) await video.current.requestPictureInPicture();
      else notify("This browser doesn’t support picture in picture.");
    } catch { notify("Picture in picture isn’t available for this video."); }
  }, []);
  useEffect(() => {
    const v = video.current!;
    const update = () => setPinned(document.pictureInPictureElement === v);
    v.addEventListener("enterpictureinpicture", update); v.addEventListener("leavepictureinpicture", update);
    return () => { v.removeEventListener("enterpictureinpicture", update); v.removeEventListener("leavepictureinpicture", update); };
  }, []);
  useEffect(() => { const on = () => setFull(!!document.fullscreenElement); on(); document.addEventListener("fullscreenchange", on); return () => document.removeEventListener("fullscreenchange", on); }, []);
  useEffect(() => { video.current!.volume = prefs.volume; }, [prefs.volume]);

  // A double click changes the window without toggling the transport twice.
  const clickTimer = useRef<ReturnType<typeof setTimeout>>(undefined);
  useEffect(() => () => clearTimeout(clickTimer.current), []);

  // ---- Controls that hide ----
  const sleep = useRef<ReturnType<typeof setTimeout>>(undefined);
  const wake = useCallback(() => { setAwake(true); clearTimeout(sleep.current); sleep.current = setTimeout(() => setAwake(false), 2800); }, []);
  useEffect(() => { wake(); return () => clearTimeout(sleep.current); }, [wake, paused]);
  const shown = awake || paused || !!error;
  const intros = useIntros(server, item, media.duration ?? item.duration ?? Math.round(length * 1000), prefs.useIntroDB);
  const ms = time * 1000, credits = item.Marker?.findLast((m) => m.type === "credits");
  const ending = !!next && !stay && length > 60 && ms >= (credits?.startTimeOffset ?? length * 1000 - 20_000);
  const marker = !error && !waiting && !ending ? activeMarker(item, intros, ms, Math.round(length * 1000)) : undefined;

  const keys = useRef<(e: KeyboardEvent) => void>(undefined);
  keys.current = (e) => {
    if (e.metaKey || e.ctrlKey || e.altKey || e.defaultPrevented) return;
    const v = video.current!, k = e.key.length === 1 ? e.key.toLowerCase() : e.key, onControl = (e.target as HTMLElement).closest("button, input");
    if (e.repeat && ["p", "f", "k", " ", "Escape", "Enter"].includes(k)) return;
    const act: Record<string, () => void> = {
      k: toggle, ArrowLeft: () => skip(-10), ArrowRight: () => skip(10), j: () => skip(-10), l: () => skip(10), ArrowUp: () => settings.set({ volume: Math.min(1, prefs.volume + 0.05) }), ArrowDown: () => settings.set({ volume: Math.max(0, prefs.volume - 0.05) }),
      m: () => { v.muted = !v.muted; }, f: fullscreen, p: pin, c: () => chooseSub(sub ? undefined : lastSub.current), n: playNext, i: () => setStats((s) => !s), ">": () => chooseSpeed(Math.min(3, speed + 0.25)), "<": () => chooseSpeed(Math.max(0.5, speed - 0.25)), Escape: full ? fullscreen : leave,
      ...(onControl ? {} : { " ": toggle }),
      ...(!onControl && !e.repeat && marker?.type === "intro" ? { Enter: () => seek(marker.endTimeOffset / 1000) } : {}),
      ...Object.fromEntries(Array.from({ length: 10 }, (_, n) => [String(n), () => seek((length * n) / 10)])),
    };
    if (act[k]) { e.preventDefault(); act[k]!(); }
    wake();
  };
  useEffect(() => { const on = (e: KeyboardEvent) => keys.current?.(e); addEventListener("keydown", on); return () => { removeEventListener("keydown", on); closeMenu(); }; }, []);

  useEffect(() => {
    const m = navigator.mediaSession;
    if (!m) return;
    m.metadata = new MediaMetadata({ title: item.title, artist: item.type === "episode" ? item.grandparentTitle : String(item.year ?? ""), artwork: [{ src: server.image(still(item), 640, 360) ?? "", sizes: "640x360", type: "image/jpeg" }] });
    const act: [MediaSessionAction, MediaSessionActionHandler | null][] = [["play", toggle], ["pause", toggle], ["seekbackward", () => skip(-10)], ["seekforward", () => skip(10)], ["seekto", (d) => d.seekTime !== undefined && seek(d.seekTime)], ["nexttrack", next ? playNext : null]];
    for (const [name, handler] of act) try { m.setActionHandler(name, handler); } catch { /* not supported here */ }
    return () => { m.metadata = null; for (const [name] of act) try { m.setActionHandler(name, null); } catch { /* not supported here */ } };
  }, [item, next, playNext, seek, skip, toggle, server]);

  // ---- What's on screen ----
  const cue = cues.filter((c) => time >= c.start && time < c.end), chapter = item.Chapter?.findLast((c) => ms >= c.startTimeOffset);
  const v = video.current;
  return (
    <div className="screen" data-idle={!shown} onPointerMove={(e) => e.pointerType === "mouse" && wake()} onPointerDown={wake}>
      <video ref={video} playsInline autoPlay={false} onClick={(e) => {
        if ((e.nativeEvent as globalThis.PointerEvent).pointerType === "touch") return;
        clearTimeout(clickTimer.current);
        if (e.detail < 2) clickTimer.current = setTimeout(toggle, 260);
      }} onDoubleClick={() => { clearTimeout(clickTimer.current); void fullscreen(); }}
      onTimeUpdate={(e) => setTime(e.currentTarget.currentTime)} onDurationChange={(e) => { const d = e.currentTarget.duration; if (Number.isFinite(d) && d > 1) setLength(d); }}
        onPlay={() => setPaused(false)} onPause={() => setPaused(true)} onWaiting={() => setWaiting(true)} onPlaying={(e) => { setWaiting(false); e.currentTarget.playbackRate = speed; }} onCanPlay={() => setWaiting(false)} onVolumeChange={wake}
        onEnded={() => (next && prefs.autoplay ? playNext() : leave())} />
      {cue.length > 0 && <div className="subtitles" data-lift={shown} style={{ "--scale": prefs.subtitleScale } as CSSProperties}>{cue.map((c, i) => <p key={i}><Styled text={c.text} /></p>)}</div>}
      {waiting && !error && <Loading />}
      {error && <div className="problem"><h2>This won't play</h2><p>{error}</p><div className="actions"><button className="button primary" onClick={() => again({ method: server.transcode ? firstMethod(media, part, plan.quality, audio, plan.burn) : plan.method })}>Try again</button>{server.transcode && localMethod(plan.method) && <button className="button quiet" onClick={() => again({method: plexMethod(media, part)})}>Use Plex playback</button>}{server.transcode && plan.quality === "original" && <button className="button quiet" onClick={() => chooseQuality("1080")}>Convert to 1080p</button>}<button className="button quiet" onClick={leave}>Close</button></div></div>}

      <header className="top"><button className="icon-button" aria-label="Close player" onClick={leave}><Icon name="left" size={24} /></button><div><b>{displayTitle(item)}</b><span>{item.type === "episode" ? subtitle(item) : item.year}</span></div></header>
      {stats && v && <Stats video={v} method={plan.method} source={mediaSummary(media)} container={part.container} audio={localAudio} />}
      {ending ? <UpNext item={next} auto={prefs.autoplay && !paused} play={playNext} cancel={() => setStay(true)} />
        : marker?.type === "intro" ? <SkipIntro elapsed={(ms - marker.startTimeOffset) / (marker.endTimeOffset - marker.startTimeOffset)} end={marker.endTimeOffset / 1000} seek={seek} />
        : marker?.type === "credits" && <button className="button primary skip" onClick={() => (marker.final && next ? playNext() : seek(marker.endTimeOffset / 1000))}>Skip credits</button>}

      <footer className="controls">
        <Scrubber time={time} length={length} video={v} item={item} seek={seek} thumb={server.transcode && part.indexes?.includes("sd") ? (at) => server.transcode!.thumbnail(part.id, at) : undefined} />
        <div className="buttons">
          <Control icon={paused ? "play" : "pause"} label={paused ? "Play" : "Pause"} size={28} act={toggle} /><Control icon="back10" label="Back 10 seconds" act={() => skip(-10)} /><Control icon="ahead10" label="Forward 10 seconds" act={() => skip(10)} />{next && <Control icon="next" label={`Next: ${next.title}`} act={playNext} />}
          <div className="volume"><Control icon={v?.muted || !prefs.volume ? "mute" : "volume"} label="Mute" act={() => { v!.muted = !v!.muted; }} /><input type="range" aria-label="Volume" min={0} max={1} step={0.02} value={v?.muted ? 0 : prefs.volume} style={{ "--fill": `${(v?.muted ? 0 : prefs.volume) * 100}%` } as CSSProperties} onChange={(e) => { v!.muted = false; settings.set({ volume: Number(e.target.value) }); }} /></div>
          <span className="time">{clock(time)}<i> / {clock(length)}</i></span>
          <span className="chapter">{chapter?.tag}</span>
          {!!item.Chapter?.length && <button className="icon-button" aria-label="Chapters" title="Chapters" onClick={(e) => openMenu(e, item.Chapter!.map((c, i) => ({ label: c.tag || `Chapter ${i + 1}`, hint: clock(c.startTimeOffset / 1000), checked: c === chapter, act: () => seek(c.startTimeOffset / 1000) })))}><Icon name="chapters" /></button>}
          <button className="icon-button" aria-label="Audio and subtitles" title="Audio and subtitles" data-on={!!sub} onClick={(e) => openMenu(e, [audios.length > 0 && { heading: "Audio" }, ...audios.map((s) => ({ label: streamLabel(s), checked: s.id === audio?.id, act: () => chooseAudio(s) })), "divider", { heading: "Subtitles" }, { label: "Off", checked: !sub, act: () => chooseSub() }, ...subs.map((s) => ({ label: streamLabel(s), checked: s.id === sub?.id, act: () => chooseSub(s) }))])}><Icon name="captions" /></button>
          <button className="icon-button" aria-label="Quality and speed" title="Quality and speed" onClick={(e) => openMenu(e, [...(copies.length > 1 ? [{ heading: "Version" }, ...copies.map((c) => ({ label: copyName(c), hint: copyDetail(c), checked: c.item.ratingKey === item.ratingKey && c.version === version, act: () => chooseCopy(c) })), "divider" as const] : []), ...(server.transcode ? [{ heading: "Quality" }, ...qualities.map((q) => ({ label: q.label, checked: q.id === plan.quality, act: () => chooseQuality(q.id) })), "divider" as const] : []), { heading: "Speed" }, ...[0.75, 1, 1.25, 1.5, 2].map((s) => ({ label: s === 1 ? "Normal" : `${s}×`, checked: s === speed, act: () => chooseSpeed(s) })), "divider", { label: "Playback details", checked: stats, act: () => setStats(!stats) }])}><Icon name="gauge" /></button>
          <AirPlay video={v} />
          {document.pictureInPictureEnabled && <button className="icon-button" aria-label="Picture in picture" aria-keyshortcuts="P" aria-pressed={pinned} data-on={pinned} title={pinned ? "Return to player (P)" : "Picture in picture (P)"} onClick={pin}><Icon name="pip" size={22} /></button>}
          <Control icon={full ? "unfull" : "full"} label={full ? "Leave full screen" : "Full screen"} act={fullscreen} />
        </div>
      </footer>
    </div>
  );
}

const Control = ({ icon, label, act, size = 22 }: { icon: IconName; label: string; act: () => void; size?: number }) => <button className="icon-button" aria-label={label} title={label} onClick={act}><Icon name={icon} size={size} /></button>;

function SkipIntro({ elapsed, end, seek }: { elapsed: number; end: number; seek: (seconds: number) => void }) {
  return (
    <button className="button primary skip skip-intro" aria-keyshortcuts="Enter" title={"Skip to " + clock(end) + " (Enter)"} onClick={() => seek(end)}>
      <svg width="26" height="26" viewBox="0 0 26 26" aria-hidden="true" fill="none" stroke="currentColor" strokeWidth="2">
        <circle cx="13" cy="13" r="11.5" opacity=".16" />
        <circle cx="13" cy="13" r="11.5" pathLength="1" strokeDasharray="1" strokeDashoffset={1 - elapsed} strokeLinecap="round" transform="rotate(-90 13 13)" />
        <path d="M9 8.9Q9 8 10 8.5L15.6 12.3Q16.5 13 15.6 13.7L10 17.5Q9 18 9 17.1Z" fill="currentColor" stroke="none" />
        <path d="M17 9v8" strokeLinecap="round" />
      </svg>
      Skip Intro
    </button>
  );
}

/** Safari only. */
function AirPlay({ video }: { video: HTMLVideoElement | null }) {
  const [here, set] = useState(false), v = video as (HTMLVideoElement & { webkitShowPlaybackTargetPicker?: () => void }) | null;
  useEffect(() => { if (!v?.webkitShowPlaybackTargetPicker) return; const on = (e: Event) => set((e as Event & { availability: string }).availability === "available"); v.addEventListener("webkitplaybacktargetavailabilitychanged", on); return () => v.removeEventListener("webkitplaybacktargetavailabilitychanged", on); }, [v]);
  return here ? <Control icon="airplay" label="AirPlay" act={() => v!.webkitShowPlaybackTargetPicker!()} /> : null;
}

/** Italic, bold and underline are the only markup subtitles get. */
function Styled({ text }: { text: string }) {
  let style: CSSProperties = {};
  return text.split(/(<\/?[^>]+>|\n)/).map((bit, i) => {
    if (bit === "\n") return <br key={i} />;
    const tag = /^<(\/?)([biu])>$/i.exec(bit);
    if (tag) { const off = !!tag[1], k = tag[2]!.toLowerCase(); style = { ...style, ...(k === "i" ? { fontStyle: off ? undefined : "italic" } : k === "b" ? { fontWeight: off ? undefined : 700 } : { textDecoration: off ? undefined : "underline" }) }; return null; }
    return bit.startsWith("<") ? null : <span key={i} style={style}>{bit}</span>;
  });
}

function Scrubber({ time, length, video, item, seek, thumb }: { time: number; length: number; video: HTMLVideoElement | null; item: Item; seek: (t: number) => void; thumb?: (t: number) => string }) {
  const track = useRef<HTMLDivElement>(null), [hover, setHover] = useState<number>(), [dragging, setDragging] = useState(false);
  const at = (e: PointerEvent) => { const r = track.current!.getBoundingClientRect(); return Math.max(0, Math.min(1, (e.clientX - r.left) / r.width)); };
  const pct = (t: number) => `${length ? Math.min(100, (t / length) * 100) : 0}%`, now = dragging && hover !== undefined ? hover * length : time;
  let buffered = 0;
  if (video) for (let i = 0; i < video.buffered.length; i++) if (video.buffered.start(i) <= time + 1) buffered = Math.max(buffered, video.buffered.end(i));
  const spot = (hover ?? 0) * length, chapter = item.Chapter?.findLast((c) => spot * 1000 >= c.startTimeOffset);
  return (
    <div className="scrub" ref={track} role="slider" tabIndex={0} aria-label="Position" aria-valuemin={0} aria-valuemax={Math.round(length)} aria-valuenow={Math.round(time)} aria-valuetext={`${clock(time)} of ${clock(length)}`} data-dragging={dragging}
      onPointerDown={(e) => { e.currentTarget.setPointerCapture(e.pointerId); setDragging(true); setHover(at(e)); }} onPointerMove={(e) => setHover(at(e))} onPointerLeave={() => !dragging && setHover(undefined)}
      onPointerUp={(e) => { if (!dragging) return; setDragging(false); seek(at(e) * length); if (e.pointerType !== "mouse") setHover(undefined); }} onPointerCancel={() => { setDragging(false); setHover(undefined); }}>
      <div className="line"><i className="buffered" style={{ width: pct(buffered) }} /><i className="played" style={{ width: pct(now) }} />{item.Chapter?.slice(1).map((c) => <i key={c.index} className="mark" style={{ left: pct(c.startTimeOffset / 1000) }} />)}</div>
      <b className="knob" style={{ left: pct(now) }} />
      {hover !== undefined && length > 0 && <div className="peek" style={{ left: `clamp(100px, ${hover * 100}%, calc(100% - 100px))` }}>{thumb && <img src={thumb(Math.round(spot / 5) * 5)} alt="" />}<span>{chapter?.tag && <em>{chapter.tag}</em>}{clock(spot)}</span></div>}
    </div>
  );
}

function UpNext({ item, auto, play, cancel }: { item: Item; auto: boolean; play: () => void; cancel: () => void }) {
  const [left, setLeft] = useState(10);
  useEffect(() => { if (!auto) return; if (left <= 0) return play(); const t = setTimeout(() => setLeft(left - 1), 1000); return () => clearTimeout(t); }, [left, auto, play]);
  return (
    <aside className="up-next" aria-label="Up next">
      <Picture path={still(item)} width={320} height={180} />
      <div><small>{auto ? `Next in ${left}` : "Up next"}</small><b>{item.title}</b><span>{item.type === "episode" ? subtitle(item).split(" · ")[0] : runtime(item)}</span>
        <div className="actions"><button className="button primary" onClick={play}><Icon name="play" size={16} />Play now</button><button className="button quiet" onClick={cancel}>Watch credits</button></div></div>
    </aside>
  );
}

function Stats({ video, method, source, container, audio }: { video: HTMLVideoElement; method: Method; source: string; container?: string; audio: string }) {
  const [, tick] = useState(0);
  useEffect(() => { const t = setInterval(() => tick((n) => n + 1), 1000); return () => clearInterval(t); }, []);
  const frames = video.getVideoPlaybackQuality?.(), end = video.buffered.length ? video.buffered.end(video.buffered.length - 1) : 0;
  return <dl className="stats">{[["Method", methodName[method]], ...(audio ? [["Audio",audio]] : []), ["File", `${source} · ${container?.toUpperCase() ?? ""}`], ["Showing", `${video.videoWidth} × ${video.videoHeight}`], ["Dropped frames", `${frames?.droppedVideoFrames ?? 0} of ${frames?.totalVideoFrames ?? 0}`], ["Buffered ahead", `${Math.max(0, end - video.currentTime).toFixed(0)} s`]].map(([k, v]) => <div key={k}><dt>{k}</dt><dd>{v}</dd></div>)}</dl>;
}
