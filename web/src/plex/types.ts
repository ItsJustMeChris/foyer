// Plex's own JSON shapes, limited to what Foyer reads.
import type { Quality } from "../lists/copies.ts";

export type Kind = "movie" | "show" | "season" | "episode" | "clip" | "collection" | "playlist";
export interface Tag { id?: number | string; tag: string; role?: string; thumb?: string }
export interface Colors { topLeft: string; topRight: string; bottomRight: string; bottomLeft: string }
export interface Stream {
  id: number; streamType: 1 | 2 | 3 | 4; index?: number; codec?: string; key?: string; language?: string; languageTag?: string; title?: string;
  displayTitle?: string; extendedDisplayTitle?: string; channels?: number; selected?: boolean; forced?: boolean; bitDepth?: number; DOVIPresent?: boolean; DOVIProfile?: number; colorTrc?: string;
}
export interface Part { id: number; key: string; duration?: number; file?: string; size?: number; container?: string; indexes?: string; Stream?: Stream[] }
export interface Media {
  id: number; duration?: number; bitrate?: number; width?: number; height?: number; videoResolution?: string; videoCodec?: string; videoProfile?: string; audioCodec?: string;
  audioChannels?: number; container?: string; title?: string; Part?: Part[];
}
export interface Chapter { index: number; tag?: string; startTimeOffset: number; endTimeOffset: number }
export interface Marker { type: "intro" | "credits" | "commercial"; startTimeOffset: number; endTimeOffset: number; final?: boolean }
export interface Item {
  ratingKey: string; key: string; guid?: string; type: Kind; title: string; originalTitle?: string; tagline?: string; summary?: string; studio?: string; year?: number;
  contentRating?: string; rating?: number; audienceRating?: number; addedAt?: number; duration?: number; viewOffset?: number; viewCount?: number; index?: number; parentIndex?: number;
  leafCount?: number; viewedLeafCount?: number; childCount?: number; thumb?: string; art?: string; composite?: string; parentThumb?: string; grandparentThumb?: string; grandparentArt?: string;
  parentTitle?: string; grandparentTitle?: string; parentRatingKey?: string; grandparentRatingKey?: string; playlistItemID?: number;
  librarySectionID?: number | string; librarySectionTitle?: string; editionTitle?: string;
  /** Worked out by Foyer when it indexes the library. Never sent by the server. */
  quality?: Quality;
  /** When a provider already has the parent series metadata, keep its IDs separate from the episode's. */
  seriesGuids?: { id: string }[];
  Guid?: { id: string }[]; Genre?: Tag[]; Director?: Tag[]; Writer?: Tag[]; Role?: Tag[]; Media?: Media[]; Chapter?: Chapter[]; Marker?: Marker[];
  Image?: { type: string; url: string }[]; UltraBlurColors?: Colors; Extras?: { Metadata?: Item[] }; OnDeck?: { Metadata?: Item[] | Item };
}
export interface Hub { hubIdentifier: string; title: string; type?: string; key?: string; more?: boolean; Metadata?: Item[] }
export interface Section { key: string; title: string; type: string }
export interface FilterValue { key: string; title: string }
export interface Container { size?: number; totalSize?: number; machineIdentifier?: string; Metadata?: Item[]; Hub?: Hub[]; Directory?: (Section & FilterValue)[]; generalDecisionCode?: number; generalDecisionText?: string; transcodeDecisionText?: string }
export interface User { id: number; uuid: string; title?: string; username?: string; friendlyName?: string; thumb?: string; protected?: boolean }
export interface ServerInfo { name: string; clientIdentifier: string; provides: string; owned: boolean; presence: boolean; accessToken: string | null; sourceTitle: string | null; connections: { uri: string; address?: string; port?: number; local: boolean; relay: boolean }[] }

export const isPlayable = (i: Item) => i.type === "movie" || i.type === "episode" || i.type === "clip";
export const isVideo = (i: Item) => ["movie", "show", "season", "episode", "clip", "collection", "playlist"].includes(i.type);
export const isWatched = (i: Item) => (i.type === "show" || i.type === "season" ? !!i.leafCount && i.viewedLeafCount === i.leafCount : !!i.viewCount && !i.viewOffset);
export const unwatched = (i: Item) => (i.type === "show" || i.type === "season" ? Math.max(0, (i.leafCount ?? 0) - (i.viewedLeafCount ?? 0)) : 0);
export const progress = (i: Item) => (i.viewOffset && i.duration ? Math.min(1, i.viewOffset / i.duration) : 0);
export const poster = (i: Item) => (i.type === "episode" ? (i.grandparentThumb ?? i.parentThumb ?? i.thumb) : (i.thumb ?? i.composite ?? i.parentThumb));
export const still = (i: Item) => (i.type === "episode" || i.type === "clip" ? (i.thumb ?? i.grandparentArt ?? i.art) : (i.art ?? i.thumb));
export const backdrop = (i: Item) => i.art ?? i.grandparentArt ?? i.thumb;
export const clearLogo = (i: Item) => i.Image?.find((x) => x.type === "clearLogo")?.url;
export const displayTitle = (i: Item) => (i.type === "episode" ? (i.grandparentTitle ?? i.title) : i.title);
export const episodeCode = (i: Item) => (i.type === "episode" && i.index != null ? `${i.parentIndex != null ? `S${i.parentIndex} ` : ""}E${i.index}` : "");
export const onDeck = (i: Item) => [i.OnDeck?.Metadata ?? []].flat()[0];
export const userName = (u?: User | null) => u?.friendlyName || u?.title || u?.username || "Guest";
const plural = (n: number, word: string) => `${n} ${word}${n === 1 ? "" : "s"}`;
export function subtitle(i: Item): string {
  switch (i.type) {
    case "episode": return [episodeCode(i), i.title].filter(Boolean).join(" · ");
    case "season": return i.leafCount ? plural(i.leafCount, "episode") : "";
    case "show": return i.childCount ? plural(i.childCount, "season") : String(i.year ?? "");
    case "collection": case "playlist": { const n = i.childCount ?? i.leafCount; return n != null ? plural(n, "item") : ""; }
    default: return String(i.year ?? "");
  }
}
const hm = (ms: number) => { const m = Math.max(1, Math.round(ms / 60000)); return m >= 60 ? `${Math.floor(m / 60)}h ${m % 60}m` : `${m}m`; };
export const runtime = (i: Item) => (i.duration ? hm(i.duration) : "");
export const remaining = (i: Item) => (i.duration && i.viewOffset ? `${hm(i.duration - i.viewOffset)} left` : "");
const codecNames: Record<string, string> = { hevc: "HEVC", h264: "H.264", av1: "AV1", truehd: "TrueHD", dca: "DTS", "dca-ma": "DTS-HD MA", eac3: "Dolby Digital+", ac3: "Dolby Digital", aac: "AAC", flac: "FLAC", opus: "Opus" };
export const codecName = (c?: string) => (c ? (codecNames[c.toLowerCase()] ?? c.toUpperCase()) : "");
export const resolution = (m?: Media) => { const r = m?.videoResolution?.toLowerCase(); return !r ? "" : r === "4k" ? "4K" : r === "sd" ? "SD" : `${r}p`; };
export function dynamicRange(m?: Media) { const v = m?.Part?.[0]?.Stream?.find((s) => s.streamType === 1); return v?.DOVIPresent ? "Dolby Vision" : v?.colorTrc === "smpte2084" || v?.colorTrc === "arib-std-b67" ? "HDR" : ""; }
export const mediaSummary = (m: Media) => [resolution(m), dynamicRange(m), codecName(m.videoCodec), [codecName(m.audioCodec), ({ 1: "Mono", 2: "Stereo", 6: "5.1", 7: "6.1", 8: "7.1" } as Record<number, string>)[m.audioChannels ?? 0]].filter(Boolean).join(" ")].filter(Boolean).join(" · ");
export const streamLabel = (s: Stream) => s.extendedDisplayTitle ?? s.displayTitle ?? s.title ?? s.language ?? "Unknown";
