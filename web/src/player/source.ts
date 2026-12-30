import type Hls from "hls.js";
import type { PlexProvider as Server } from "../plex/api.ts";
import { identity, PlexError, withQuery } from "../plex/client.ts";
import type { Item, Media, Part, Stream } from "../plex/types.ts";

export const qualities = [
  { id: "original", label: "Original" }, { id: "2160", label: "4K · 40 Mbps", kbps: 40_000, size: "3840x2160" }, { id: "1080h", label: "1080p · 20 Mbps", kbps: 20_000, size: "1920x1080" }, { id: "1080", label: "1080p · 8 Mbps", kbps: 8_000, size: "1920x1080" },
  { id: "720", label: "720p · 4 Mbps", kbps: 4_000, size: "1280x720" }, { id: "480", label: "480p · 1.5 Mbps", kbps: 1_500, size: "854x480" },
] as const satisfies { id: string; label: string; kbps?: number; size?: string }[];
export type Quality = (typeof qualities)[number]["id"];

/** Direct playback and local remuxing both read the original library part. */
export type Method = "hls" | "direct" | "browser" | "repackage" | "convert";
export const methodName: Record<Method, string> = { hls: "Streaming HLS", direct: "Playing the original file", browser: "Local remux · original video", repackage: "Repackaged by the server", convert: "Converted by the server" };

const videoCodecs: Record<string, string> = { h264: "avc1.640029", hevc: "hvc1.2.4.L153.B0", av1: "av01.0.12M.10", vp9: "vp09.00.51.08" };
const audioCodecs: Record<string, string> = { aac: "mp4a.40.2", ac3: "ac-3", eac3: "ec-3", mp3: "mp3", opus: "opus", flac: "flac" };
const containers: Record<string, string> = { mp4: "video/mp4", mov: "video/mp4", m4v: "video/mp4", webm: "video/webm" };
const mse = () => window.MediaSource ?? (window as unknown as { ManagedMediaSource?: typeof MediaSource }).ManagedMediaSource;
const canStream = (codec?: string) => !!codec && !!mse()?.isTypeSupported(`video/mp4; codecs="${codec}"`);

export const streams = (part: Part | undefined, type: Stream["streamType"]) => part?.Stream?.filter((s) => s.streamType === type) ?? [];
/** Text subtitles are drawn by Foyer. Picture subtitles have to be drawn into the video by the server. */
export const isText = (s: Stream) => !/pgs|hdmv|vobsub|dvd|dvb/i.test(s.codec ?? "");

/** Whether this browser can play the untouched file with this audio track. */
export function canPlayDirectly(media: Media, part: Part, audio?: Stream): boolean {
  const type = containers[part.container ?? media.container ?? ""], video = streams(part, 1)[0], tracks = streams(part, 2), codec = video?.codec ?? media.videoCodec ?? "";
  const v = videoCodecs[codec], a = audioCodecs[audio?.codec ?? media.audioCodec ?? ""];
  if (!type || !v || (tracks.length && !a)) return false;
  // Browsers only play the first audio track of a file, can't decode 10-bit H.264, and show Dolby Vision profile 5 in false colours.
  if ((audio && tracks[0] && audio.id !== tracks[0].id) || (codec === "h264" && (video?.bitDepth ?? 8) > 8) || Number(video?.DOVIProfile) === 5) return false;
  return document.createElement("video").canPlayType(`${type}; codecs="${[v, tracks.length ? a : ""].filter(Boolean).join(", ")}"`) !== "";
}
export function firstMethod(media: Media, part: Part, quality: Quality, audio: Stream | undefined, burn: boolean): Method {
  if (quality !== "original" || burn) return "convert";
  if (canPlayDirectly(media, part, audio)) return "direct";
  if (canRemux(media, part)) return "browser";
  return plexMethod(media, part);
}

export const localMethod = (method: Method) => method === "direct" || method === "browser";
export function canRemux(media: Media, part: Part) {
  const container = (part.container || media.container || part.key.split("?")[0]?.split(".").pop() || "").toLowerCase();
  const track = streams(part, 1)[0];
  // DV5 requires Dolby processing. Playing the base layer as ordinary HEVC gives false colours.
  return ["mkv", "matroska", "webm", "mp4", "mov", "m4v"].includes(container)
    && Number(track?.DOVIProfile) !== 5 && typeof window !== "undefined" && !!mse()
    && typeof WebAssembly !== "undefined";
}
export function plexMethod(media: Media, part: Part): Method {
  const video = streams(part, 1)[0];
  if (Number(video?.DOVIProfile) === 5) return "convert";
  const codec = video?.codec ?? media.videoCodec;
  return codec === "h264" || (codec === "hevc" && canStream(videoCodecs.hevc)) ? "repackage" : "convert";
}

export interface Request { item: Item; media: number; quality: Quality; method: Method; burn: boolean; session: string }
export function transcodeQuery(server: Server, { item, media, quality, method, burn, session }: Request): Record<string, string | number | undefined> {
  const q: { kbps?: number; size?: string } = (qualities.find((x) => x.id === quality) as { kbps?: number; size?: string } | undefined) ?? {}, copy = method === "repackage" && quality === "original" && !burn;
  const audio = ["aac", ...["ac3", "eac3"].filter((c) => canStream(audioCodecs[c]))].join(","), hevc = method === "repackage" && canStream(videoCodecs.hevc);
  // No offset: the playlist covers the whole film and the player seeks within it, as Plex's own web client does.
  return {
    path: `/library/metadata/${item.ratingKey}`, mediaIndex: media, partIndex: 0, protocol: "hls", directPlay: 0, directStream: copy ? 1 : 0, directStreamAudio: 1, videoBitrate: q.kbps, videoResolution: q.size, videoQuality: 100,
    subtitles: burn ? "burn" : "none", advancedSubtitles: "burn", location: server.local ? "lan" : "wan", mediaBufferSize: 102_400, transcodeSessionId: session, session, "X-Plex-Session-Identifier": session, "X-Plex-Client-Profile-Name": "Generic",
    // Browsers only take HEVC in fragmented MP4. H.264 is safest in MPEG-TS.
    "X-Plex-Client-Profile-Extra": `add-transcode-target(type=videoProfile&context=streaming&protocol=hls&container=${hevc ? "mp4" : "mpegts"}&videoCodec=${hevc ? "hevc,h264" : "h264"}&audioCodec=${audio}&replace=true)`,
  };
}

export async function sourceURL(server: Server, request: Request): Promise<string> {
  if (localMethod(request.method)) return server.url(request.item.Media![request.media]!.Part![0]!.key);
  const query = transcodeQuery(server, request), decision = await server.get("/video/:/transcode/universal/decision", query);
  // 1xxx is yes; anything from 2000 up is a refusal with a readable reason.
  if ((decision.generalDecisionCode ?? 0) >= 2000) throw new PlexError(decision.transcodeDecisionText ?? decision.generalDecisionText ?? "The server can't convert this file.");
  return server.url("/video/:/transcode/universal/start.m3u8", { ...query, ...identity });
}

/** Points the video element at a source. Returns a function that lets go of it. */
export async function attach(video: HTMLVideoElement, url: string, method: Exclude<Method, "browser">, start: number, failed: (why: string) => void): Promise<() => void> {
  const onError = () => { if (video.error) failed(video.error.message || "This browser can't play the file."); };
  const seek = () => { if (start > 0) video.currentTime = start; };
  const native = () => {
    video.addEventListener("error", onError); video.addEventListener("loadedmetadata", seek, { once: true }); video.src = url;
    return () => { video.removeEventListener("error", onError); video.removeEventListener("loadedmetadata", seek); video.removeAttribute("src"); video.load(); };
  };
  if (method === "direct") return native();
  const { default: Player } = await import("hls.js");
  if (!Player.isSupported()) return native();
  const patient = { maxTimeToFirstByteMs: 30_000, maxLoadTimeMs: 60_000, timeoutRetry: { maxNumRetry: 3, retryDelayMs: 500, maxRetryDelayMs: 4000 }, errorRetry: { maxNumRetry: 6, retryDelayMs: 800, maxRetryDelayMs: 6000 } };
  const hls: Hls = new Player({ startPosition: start, maxBufferLength: 40, maxMaxBufferLength: 90, backBufferLength: 60, fragLoadPolicy: { default: patient }, manifestLoadPolicy: { default: patient }, playlistLoadPolicy: { default: patient } });
  let recovered = false;
  hls.on(Player.Events.ERROR, (_, data) => {
    if (!data.fatal) return;
    if (data.type === Player.ErrorTypes.MEDIA_ERROR && !recovered) { recovered = true; hls.recoverMediaError(); return; }
    failed(data.type === Player.ErrorTypes.NETWORK_ERROR ? "The server stopped sending the video." : "This browser couldn't decode the video.");
  });
  hls.loadSource(url);
  hls.attachMedia(video);
  return () => hls.destroy();
}

// ---- Subtitles ----
export interface Cue { start: number; end: number; text: string }
const seconds = (t: string) => t.trim().replace(",", ".").split(":").reduce((n, part) => n * 60 + Number(part), 0);
/** Reads SRT, WebVTT and ASS, whichever the server sends. */
export function parseCues(text: string): Cue[] {
  const cues: Cue[] = [];
  if (/^\s*\[Script Info\]/m.test(text)) {
    for (const line of text.matchAll(/^Dialogue:\s*[^,]*,([^,]*),([^,]*),(?:[^,]*,){6}(.*)$/gm)) cues.push({ start: seconds(line[1]!), end: seconds(line[2]!), text: line[3]!.replace(/\{[^}]*\}/g, "").replace(/\\[Nn]/g, "\n").trim() });
  } else for (const block of text.replace(/\r/g, "").split(/\n{2,}/)) {
    const m = /((?:\d+:)?\d+:\d+[.,]\d+)\s*-->\s*((?:\d+:)?\d+:\d+[.,]\d+)[^\n]*\n([\s\S]+)/.exec(block);
    if (m) cues.push({ start: seconds(m[1]!), end: seconds(m[2]!), text: m[3]!.replace(/\{\\[^}]*\}/g, "").trim() });
  }
  return cues.filter((c) => c.text && c.end > c.start).sort((a, b) => a.start - b.start);
}

/** Streams a text track. Plex extracts embedded tracks as it reads the file, so cues arrive over time. */
export async function loadCues(server: Server, stream: Stream, request: Request, found: (cues: Cue[]) => void, signal: AbortSignal): Promise<void> {
  const direct = localMethod(request.method), query = { ...transcodeQuery(server, { ...request, burn: false }), directPlay: direct ? 1 : 0, subtitles: direct ? "sidecar" : "auto", advancedSubtitles: "text", ...identity };
  const url = stream.key ? withQuery(server.url(stream.key), { format: "srt", encoding: "utf-8" }) : server.url(direct ? "/subtitles/:/transcode/universal/start" : "/video/:/transcode/universal/subtitles", query);
  const res = await fetch(url, { signal, referrerPolicy: "no-referrer" });
  if (!res.ok || !res.body) throw new PlexError("The server couldn't send those subtitles.");
  let text = "", shown = 0;
  for (const reader = res.body.pipeThrough(new TextDecoderStream()).getReader(); ;) {
    const { done, value } = await reader.read();
    text += value ?? "";
    if (!done && Date.now() - shown < 1500) continue;
    shown = Date.now();
    const cues = parseCues(text);
    if (cues.length) found(cues);
    if (done) { if (!cues.length) throw new PlexError("Those subtitles are empty."); return; }
  }
}
