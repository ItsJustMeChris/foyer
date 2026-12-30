import { remux } from "./browser-remux.ts";

function hasTime(ranges: TimeRanges, time: number) {
  for (let n = 0; n < ranges.length; n++) {
    if (ranges.start(n) <= time + 0.05 && time < ranges.end(n)) return true;
  }
  return false;
}

/** Wait for the specific MSE write to finish, including on Safari. */
function write(buffer: SourceBuffer, signal: AbortSignal, action: () => void) {
  signal.throwIfAborted();
  return new Promise<void>((resolve, reject) => {
    function cleanup() {
      buffer.removeEventListener("updateend", finish);
      buffer.removeEventListener("error", finish);
      signal.removeEventListener("abort", finish);
    }
    function finish(event: Event) {
      cleanup();
      if (event.type === "updateend") resolve();
      else reject(signal.reason ?? new Error("The browser rejected the media segment."));
    }
    buffer.addEventListener("error", finish);
    buffer.addEventListener("updateend", finish);
    signal.addEventListener("abort", finish);
    try { action(); } catch (error) { cleanup(); reject(error); }
  });
}

/** Feed the original video packets to the same <video> element as direct play.
 * A seek outside the buffered window cancels both the reader and muxer, then
 * starts from the previous keyframe. There is no whole-file conversion. */
export function attachBrowserStream(video: HTMLVideoElement, url: string, start: number, audioIndex: number,
                                    failed: (why: string) => void, audioInfo: (description: string) => void) {
  const Media = window.MediaSource ?? (window as unknown as { ManagedMediaSource?: typeof MediaSource }).ManagedMediaSource;
  if (!Media) throw new Error("Media Source playback is unavailable in this browser.");
  const makeSource = () => new Media();
  const oldRemote = video.disableRemotePlayback;
  if (!window.MediaSource) video.disableRemotePlayback = true;
  let release: (() => void) | undefined;
  let closed = false;
  function tune(target: number) {
    if (closed) return;
    const resume = !video.paused;
    release?.();
    const source = makeSource();
    const blob = URL.createObjectURL(source);
    const control = new AbortController(), { signal } = control;
    let buffer: SourceBuffer | undefined, started = false;
    const reject = () => {
      if (signal.aborted) return;
      control.abort();
      clearTimeout(deadline);
      video.pause();
      failed("This browser couldn't open the original video or audio. Try another track, version or Plex playback.");
    };
    const deadline = setTimeout(reject, 35000);
    video.addEventListener("error", reject, { signal });
    video.addEventListener("canplay", () => clearTimeout(deadline), { once: true, signal });
    video.addEventListener("loadedmetadata", () => {
      started = true;
      if (target > 0) video.currentTime = Math.min(target, Math.max(0,video.duration - 0.1));
    }, { once: true, signal });
    video.addEventListener("seeking", () => {
      if (!started || !buffer || (Math.abs(video.currentTime - target) < 0.1 && video.readyState < 2)) return;
      if (hasTime(video.buffered, video.currentTime)) return;
      tune(video.currentTime);
    }, { signal });
    source.addEventListener("sourceopen", () => {
      void remux(url, target, audioIndex, signal, {
        async init(info) {
          signal.throwIfAborted();
          if (!Number.isFinite(info.duration) || info.duration <= 0) throw new Error("Missing duration.");
          source.duration = info.duration;
          buffer = source.addSourceBuffer(info.mime);
          buffer.timestampOffset = info.offset;
          audioInfo(info.audio);
        },
        async append(bytes) {
          signal.throwIfAborted();
          const sb = buffer!;
          // Backpressure applies to the range reader and WASM workers as well.
          // On large 4K sources MSE's byte quota can be hit before the time cap.
          for (;;) {
            signal.throwIfAborted();
            const at = started ? video.currentTime : target;
            const ranges = sb.buffered;
            const ahead = ranges.length ? ranges.end(ranges.length-1) - at : 0;
            if (ranges.length && ranges.start(0) + 18 < at) {
              await write(sb, signal, () => sb.remove(0,at-10));
            }
            if (ahead < 20) {
              try { await write(sb, signal, () => sb.appendBuffer(bytes)); return; }
              catch (error) {
                if (!(error instanceof DOMException && error.name === "QuotaExceededError" && ahead > 3)) throw error;
              }
            }
            await new Promise(done => setTimeout(done,180));
          }
        },
      }).then(() => {
        if (!signal.aborted && source.readyState === "open") source.endOfStream();
      }).catch(reject);
    }, { once: true, signal });
    release = () => {
      clearTimeout(deadline);
      control.abort();
      if (source.readyState === "open" && buffer?.updating) buffer.abort();
      URL.revokeObjectURL(blob);
    };
    video.src = blob;
    if (resume) void video.play().catch(() => {});
  }

  tune(start);
  return () => {
    closed = true;
    release?.();
    video.disableRemotePlayback = oldRemote;
    video.removeAttribute("src");
    video.load();
  };
}
