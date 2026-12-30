import "./player.css";
import { useEffect, useRef, useState } from "react";
import { Icon } from "../ui/icons.tsx";
import { current, time, useGuide, useStations, type Station } from "./api.ts";
import { Star, Stations, stationTitle, type Controls } from "./Stations.tsx";

type Props = Controls & {id: string; back: () => void};

export function LivePlayer(props: Props) {
  const {id, source, back} = props, sheet = useRef<HTMLDialogElement>(null);
  const page = useStations(source, {ids:[id]}, 0);
  const station = page.data?.items[0];
  useEffect(() => {
    const el = sheet.current!;
    el.showModal();
    return () => el.close();
  }, []);
  return <dialog className="tv-player" ref={sheet} onCancel={e => {e.preventDefault(); back();}} aria-label="Live player">
    {station ? <Playback key={id} {...props} station={station}/> :
      <div className="tv-empty">
        <p>{page.isPending ? "Tuning in…" : "Station unavailable"}</p>
        <button className="button quiet" onClick={back}>Back to Live TV</button>
      </div>}
  </dialog>;
}

type SafariVideo = HTMLVideoElement & {webkitEnterFullscreen?: () => void; webkitShowPlaybackTargetPicker?: () => void};
type BufferInfo = {start:number; end:number; position:number; edge:number};
const empty = {start:0, end:0, position:0, edge:0};

function Playback(props: Props & {station:Station}) {
  const {source, station, id, back, now} = props;
  const ref = useRef<SafariVideo>(null), stage = useRef<HTMLDivElement>(null);
  const [problem, fail] = useState(""), [attempt, retry] = useState(0);
  const [ts, transport] = useState(station.format === "ts");
  const [paused, pause] = useState(false), [muted, mute] = useState(false), [waiting, wait] = useState(true);
  const [buffer, range] = useState<BufferInfo>(empty);
  const [drawer, open] = useState(false), [awake, show] = useState(true);
  const timer = useRef<ReturnType<typeof setTimeout>>(undefined);
  const {guide} = useGuide(source, [id]);
  const list = guide[id] ?? [], programme = current(list, now), upcoming = list.filter(p => p.start > now);
  const behind = Math.max(0, Math.round(buffer.edge - buffer.position));
  const failed = "This stream could not be played. Check your connection or try another station.";
  const seekable = buffer.end > buffer.start + 1;
  const restart = programme && buffer.edge - (now - programme.start);
  const canRestart = seekable && restart !== undefined && restart >= buffer.start && restart <= buffer.end;
  const [native, controls] = useState(false);
  function wake() {
    show(true); clearTimeout(timer.current);
    timer.current = setTimeout(() => show(false), 3300);
  }
  function playPause() {
    const video = ref.current!;
    if (video.paused) void video.play().catch(() => fail(failed)); else video.pause();
  }
  function seek(n: number) {
    if (seekable) ref.current!.currentTime = Math.min(buffer.end, Math.max(buffer.start,n));
  }
  function full() {
    if (document.fullscreenElement) void document.exitFullscreen();
    else if (stage.current?.requestFullscreen) void stage.current.requestFullscreen().catch(() => ref.current?.webkitEnterFullscreen?.());
    else ref.current?.webkitEnterFullscreen?.();
  }
  useEffect(() => {
    function key(e: KeyboardEvent) {
      if (e.target instanceof HTMLInputElement || e.target instanceof HTMLSelectElement) return;
      if (e.key === "Escape" && drawer) { e.preventDefault(); open(false); }
      if (e.code === "Space" && !(e.target instanceof HTMLButtonElement)) { e.preventDefault(); playPause(); wake(); }
      if (e.key === "ArrowLeft" || e.key === "ArrowRight") { e.preventDefault(); seek(buffer.position + (e.key === "ArrowLeft" ? -10 : 10)); wake(); }
    }
    document.addEventListener("keydown", key);
    return () => document.removeEventListener("keydown", key);
  });

  useEffect(() => {
    const video = ref.current!;
    const url = "/api/iptv/stream/" + encodeURIComponent(id) + "/" + (ts ? "stream.ts" : "index.m3u8");
    let done = false, destroy: (() => void) | undefined, liveTime: (() => number | null) | undefined;
    fail(""); wait(true); range(empty); wake();
    function update() {
      const times = video.seekable;
      if (times.length) {
        const start = times.start(times.length-1), end = times.end(times.length-1);
        const edge = liveTime?.() ?? end;
        if (Number.isFinite(end)) range({start, end, edge, position: video.currentTime});
      }
    }
    const onError = () => { if (!done) { fail(failed); wait(false); } };
    async function tune() {
      if (ts) {
        const {default: mpegts} = await import("mpegts.js");
        if (done) return;
        mpegts.LoggingControl.enableVerbose = false;
        if (!mpegts.isSupported()) { fail("MPEG-TS needs a compatible browser. Try an HLS stream."); return; }
        const player = mpegts.createPlayer({type:"mpegts", isLive:true, url},
          {autoCleanupSourceBuffer:true,autoCleanupMaxBackwardDuration:90,autoCleanupMinBackwardDuration:45});
        destroy = () => player.destroy();
        player.on(mpegts.Events.ERROR, onError);
        player.attachMediaElement(video);
        player.load();
      } else if (station.format === "file" || video.canPlayType("application/vnd.apple.mpegurl")) {
        video.src = url;
      } else {
        const {default:Hls} = await import("hls.js");
        if (done) return;
        if (!Hls.isSupported()) { fail("This browser does not support HLS."); return; }
        const hls = new Hls({maxBufferLength:24, maxMaxBufferLength:50, backBufferLength:90, enableWebVTT:true});
        destroy = () => hls.destroy();
        liveTime = () => hls.liveSyncPosition;
        hls.on(Hls.Events.ERROR, (_event, data) => { if (data.fatal) onError(); });
        hls.loadSource(url);
        hls.attachMedia(video);
      }
      await video.play().catch(err => {
        if (done) return;
        if (err.name === "NotAllowedError") { pause(true); wait(false); }
        else if (err.name !== "AbortError") onError();
      });
    }
    video.addEventListener("error",onError);
    video.addEventListener("timeupdate",update);
    void tune().catch(onError);
    return () => {
      done = true;
      clearTimeout(timer.current);
      video.removeEventListener("error",onError);
      video.removeEventListener("timeupdate",update);
      destroy?.();
      video.removeAttribute("src");
      video.load();
    };
  }, [id, station.format, attempt, ts]);

  const button = <button className="icon-button tv-drawer-toggle" aria-label="Switch station" aria-pressed={drawer} onClick={() => open(!drawer)}><Icon name="chapters" size={25}/></button>;
  return <div className="tv-stage" ref={stage} data-awake={awake || drawer || waiting || paused || !!problem}
    onPointerMove={wake} onPointerDown={wake} onFocus={wake}>
    <header><button className="icon-button" aria-label="Back to Live TV" onClick={back}><Icon name="left" size={24}/></button>
      <span className="brand">Foyer</span><b>{station.number} &nbsp; {stationTitle(station)}{station.quality && <span className="tv-quality">{station.quality}</span>}</b>{button}</header>
    <div className="tv-picture">
      <video ref={ref} playsInline controls={native} onPlaying={() => {pause(false);wait(false);}}
        onClick={() => { if(!native) wake(); }} onDoubleClick={full} onPause={() => pause(true)} onWaiting={() => wait(true)}
        onEnded={() => fail("The live stream ended.")} onVolumeChange={() => mute(ref.current!.muted)}/>
      {waiting && !problem && <div className="loading"><i/></div>}
      {problem && <div role="alert" className="tv-empty"><p>{problem}</p><div className="actions">
        <button className="button primary" onClick={() => retry(n=>n+1)}>Retry</button>
        {(source.kind === "xtream" || station.format === "hls") && <button className="button quiet" onClick={() => transport(!ts)}>Try {ts ? "HLS" : "MPEG-TS"}</button>}
      </div></div>}
      {!native && !problem && <div className="tv-transport">
        <div className="tv-now">
          <p>{station.number} &nbsp; {stationTitle(station)}</p><h2>{programme?.title || stationTitle(station)}</h2>
          {upcoming[0] && <p>Next at {time(upcoming[0].start)} · {upcoming[0].title}</p>}
        </div>
        {seekable && <input aria-label="Seek within live buffer" type="range" min={buffer.start} max={buffer.end} value={buffer.position} step="any"
          onChange={e => seek(e.target.valueAsNumber)} style={{"--fill": (buffer.position-buffer.start)/(buffer.end-buffer.start)*100+"%"} as React.CSSProperties}/>}
        <div className="tv-buttons">
          {canRestart && <button className="icon-button" aria-label="Start over" onClick={() => seek(restart)}><Icon name="refresh"/></button>}
          <button className="icon-button" aria-label={paused ? "Play" : "Pause"} onClick={playPause}><Icon name={paused?"play":"pause"} size={24}/></button>
          <button aria-label={muted ? "Unmute" : "Mute"} className="icon-button" onClick={() => {ref.current!.muted=!muted;}}><Icon name={muted?"mute":"volume"}/></button>
          {seekable && behind > 8 ? <button className="button quiet tv-return" onClick={() => {seek(buffer.edge);if(paused)playPause();}}>Go live</button> : <b className="tv-live">Live</b>}
          <span/>
          {document.pictureInPictureEnabled && <button className="icon-button tv-pip" aria-label="Picture in picture"
            onClick={() => void (document.pictureInPictureElement ? document.exitPictureInPicture() : ref.current!.requestPictureInPicture()).catch(wake)}><Icon name="pip"/></button>}
          {ref.current?.webkitShowPlaybackTargetPicker && <button className="icon-button" aria-label="AirPlay" onClick={() => ref.current?.webkitShowPlaybackTargetPicker?.()}><Icon name="airplay"/></button>}
          <button className="icon-button" aria-label="Use browser controls" onClick={() => controls(true)}><Icon name="more" /></button>
          <button className="icon-button" aria-label="Fullscreen" onClick={full}><Icon name="full"/></button>
        </div>
      </div>}
    </div>
    {native && <button className="button quiet tv-custom" onClick={() => controls(false)}>Foyer controls</button>}
    <section className="tv-upcoming">
      <div><h2>{programme?.title || stationTitle(station)}</h2><Star {...props}/></div>
      <p>{programme ? time(programme.start) + " – " + time(programme.end) : station.groupLabel || station.group}</p>
      {programme?.description && <p>{programme.description}</p>}
      {!!upcoming.length && <h3>Up next on {stationTitle(station)}</h3>}
      {upcoming.slice(0,5).map((p,i) => <div key={i}><strong>{p.title}</strong><small>{time(p.start)}</small></div>)}
      <button className="button quiet" onClick={() => open(true)}><Icon name="chapters"/>Switch station</button>
    </section>
    {drawer && <aside className="tv-zap">
      <div><h2>Live TV</h2><button className="icon-button" aria-label="Close station list" onClick={() => open(false)}><Icon name="close"/></button></div>
      <Stations {...props} playing={id} play={channel => {open(false); props.play(channel);}}/>
    </aside>}
  </div>;
}
