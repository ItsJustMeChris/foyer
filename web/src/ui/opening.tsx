import { del, get, set } from "idb-keyval";
import { useEffect, useRef, useState } from "react";
import { type Channel, openingOf } from "../lists/channels.ts";
import { drawOpening, lasts } from "./openings.ts";

// ---- The viewer's own clips stay in this browser ----
const clipKey = (id: string) => `opening:${id}`;
export const loadClip = (id: string) => get<Blob>(clipKey(id)).catch(() => undefined);
export const saveClip = (id: string, clip?: Blob) => (clip ? set(clipKey(id), clip) : del(clipKey(id)));
/** Whether this browser can play the file. */
export const playsHere = (file: Blob) => new Promise<boolean>((done) => {
  const v = document.createElement("video"), url = URL.createObjectURL(file), end = (ok: boolean) => { clearTimeout(timer); URL.revokeObjectURL(url); done(ok); }, timer = setTimeout(() => end(false), 6000);
  v.onloadeddata = () => end(v.videoWidth > 0); v.onerror = () => end(false); v.preload = "auto"; v.muted = true; v.src = url;
});

export function OpeningCanvas({ channel, done }: { channel: Channel; done: () => void }) {
  const ref = useRef<HTMLCanvasElement>(null), latest = useRef(done); latest.current = done;
  useEffect(() => {
    const canvas = ref.current!, g = canvas.getContext("2d")!, length = lasts(channel); let frame = 0, start = 0, stopped = false;
    const draw = (now: number) => {
      start ||= now;
      const { clientWidth: w, clientHeight: h } = canvas, dpr = Math.min(2, devicePixelRatio || 1), t = (now - start) / 1000;
      if (canvas.width !== Math.round(w * dpr) || canvas.height !== Math.round(h * dpr)) { canvas.width = Math.round(w * dpr); canvas.height = Math.round(h * dpr); }
      g.setTransform(dpr, 0, 0, dpr, 0, 0);
      drawOpening(g, channel, w, h, t);
      // Keeps moving while it fades out.
      if (t >= length && !stopped) { stopped = true; latest.current(); }
      if (t < length + 1) frame = requestAnimationFrame(draw);
    };
    // The lettering has to be there on the first frame.
    let gone = false;
    void Promise.race([document.fonts.ready, new Promise((r) => setTimeout(r, 400))]).then(() => { if (!gone) frame = requestAnimationFrame(draw); });
    return () => { gone = true; cancelAnimationFrame(frame); };
  }, [channel]);
  return <canvas ref={ref} />;
}

/** Shown whole over a blurred copy of itself, so there are never bars around it. */
function Clip({ blob, done }: { blob: Blob; done: () => void }) {
  const [url, setURL] = useState<string>();
  useEffect(() => { const u = URL.createObjectURL(blob); setURL(u); return () => URL.revokeObjectURL(u); }, [blob]);
  // Sound needs a click first. Coming straight from a link there hasn't been one, so play it silently.
  const play = (v: HTMLVideoElement | null) => { if (v?.paused) void v.play().catch(() => { v.muted = true; return v.play().catch(done); }); };
  return url ? <><video className="behind" src={url} muted autoPlay playsInline /><video ref={play} src={url} playsInline onEnded={done} onError={done} /></> : null;
}

/** Fills the window the first time a channel is entered. A click or key skips it. */
export function Opening({ channel, done }: { channel: Channel; done: () => void }) {
  const [leaving, leave] = useState(false), [clip, setClip] = useState<Blob | null>(), wants = openingOf(channel) === "clip";
  const end = useRef(() => leave(true)).current;
  useEffect(() => { if (wants) void loadClip(channel.id).then((b) => setClip(b ?? null)); }, [wants, channel.id]);
  useEffect(() => { addEventListener("keydown", end, { once: true }); return () => removeEventListener("keydown", end); }, [end]);
  useEffect(() => { if (!leaving) return; const t = setTimeout(done, 500); return () => clearTimeout(t); }, [leaving, done]);
  return <div className="opening" data-leaving={leaving} onClick={end} aria-hidden="true">{wants && clip === undefined ? null : clip ? <Clip blob={clip} done={end} /> : <OpeningCanvas channel={channel} done={end} />}</div>;
}
