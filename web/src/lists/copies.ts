import type { Hub, Item, Media } from "../plex/types.ts";

// How good a file is, and which copy of a title to prefer. Mirrors the Mac app's Copies.swift;
// both are checked against shared/fixtures/copies.json.

export type Range = 0 | 1 | 2; // standard, HDR, Dolby Vision
export interface Quality { lines: number; range: Range; likelyHDR: boolean; remux: boolean; kbps: number }
export type Preference = "best" | "hd" | "smallest";
export const preferences: { id: Preference; label: string }[] = [{ id: "best", label: "Highest quality" }, { id: "hd", label: "1080p when there is one" }, { id: "smallest", label: "Smallest file" }];

function lineCount(m: Media): number {
  const r = m.videoResolution?.toLowerCase();
  if (r === "8k") return 4320; if (r === "4k") return 2160; if (r === "sd") return 480;
  if (Number(r) > 0) return Number(r);
  // Films are cropped, so width says more than height.
  const w = m.width ?? 0;
  return !w ? 0 : w >= 7000 ? 4320 : w >= 3200 ? 2160 : w >= 1700 ? 1080 : w >= 1200 ? 720 : 480;
}
function words(text: string) {
  const all = text.toLowerCase().split(/[^\p{L}\p{N}]+/u);
  let range: Range = 0;
  if (all.some((w) => ["hdr", "hdr10", "hdr10plus", "hdr10p", "hlg"].includes(w))) range = 1;
  if (all.some((w, i) => ["dv", "dovi", "dolbyvision"].includes(w) || (w === "vision" && all[i - 1] === "dolby"))) range = 2;
  return { range, remux: all.includes("remux") || all.includes("bdremux") };
}

/** Lists leave out the stream details that say whether a file is HDR, so until those are loaded the file's name and its library's name have to do. */
export function qualityOf(m: Media, library = ""): Quality {
  const part = m.Part?.[0], lines = lineCount(m), name = words(part?.file?.split(/[/\\]/).at(-1) ?? ""), shelf = words(library), video = part?.Stream?.find((s) => s.streamType === 1);
  const range: Range = video ? (video.DOVIPresent ? 2 : video.colorTrc === "smpte2084" || video.colorTrc === "arib-std-b67" ? 1 : 0) : lines < 1080 ? 0 : (Math.max(name.range, lines >= 2160 ? shelf.range : 0) as Range);
  // 4K with ten-bit colour is nearly always HDR. Good enough to rank by, not to put on a label.
  return { lines, range, likelyHDR: range > 0 || (!video && lines >= 2160 && !!m.videoProfile?.includes("10")), remux: name.remux || (shelf.remux && lines >= 1080), kbps: m.bitrate ?? 0 };
}
export const resolutionLabel = (q: Quality) => (q.lines >= 4320 ? "8K" : q.lines >= 2160 ? "4K" : q.lines >= 720 ? `${q.lines}p` : q.lines ? "SD" : "");
export const rangeLabel = (q: Quality) => ["", "HDR", "Dolby Vision"][q.range]!;
export const qualityLabel = (q: Quality) => (q.lines ? [resolutionLabel(q), rangeLabel(q)].filter(Boolean).join(" ") : undefined);

/** Resolution, then HDR over standard, then bitrate, then Dolby Vision. Negative when `a` is better. */
export const byQuality = (a: Quality, b: Quality) => b.lines - a.lines || Number(b.likelyHDR) - Number(a.likelyHDR) || b.kbps - a.kbps || b.range - a.range;
export const best = (all: (Quality | undefined)[]) => all.filter((q) => q !== undefined).toSorted(byQuality)[0];
const order: Record<Preference, (a: Quality, b: Quality) => number> = {
  best: byQuality,
  // Up to 1080p, better is better. Beyond it, the least overshoot wins.
  hd: (a, b) => Number(a.lines > 1080) - Number(b.lines > 1080) || (a.lines <= 1080 ? byQuality(a, b) : byQuality(b, a)),
  smallest: (a, b) => Number(!a.kbps) - Number(!b.kbps) || a.kbps - b.kbps,
};
/** Most wanted first. Equals keep their order. */
export const rank = <T>(items: T[], preference: Preference, quality: (item: T) => Quality) => items.map((item) => ({ item, q: quality(item) })).sort((a, b) => order[preference](a.q, b.q)).map((x) => x.item);
export const unknown: Quality = { lines: 0, range: 0, likelyHDR: false, remux: false, kbps: 0 };

/** The same for every copy of a film, series, season or episode, whichever library it's in. */
export function titleKey(i: Item): string | undefined {
  if (!["movie", "show", "season", "episode"].includes(i.type)) return;
  // Unmatched items carry local:// ids that only mean something to themselves.
  return i.guid?.startsWith("plex://") ? i.guid : i.Guid?.find((g) => g.id.startsWith("imdb://"))?.id;
}

/** Slimmed down for the index: file details become a `quality`. */
export function indexed({ Media: media, ...item }: Item, library = ""): Item {
  const quality = best((media ?? []).map((m) => qualityOf(m, library)));
  return quality ? { ...item, quality } : item;
}

/** One playable file of a title: which library item it belongs to, and which of that item's versions it is. */
export interface Copy { id: string; item: Item; version: number; media: Media; library?: string; quality: Quality }
export const copiesIn = (item: Item): Copy[] => (item.Media ?? []).map((media, version) => ({ id: `${item.ratingKey}:${version}`, item, version, media, library: item.librarySectionTitle, quality: qualityOf(media, item.librarySectionTitle) }));
const size = (bytes: number) => (bytes >= 1e9 ? `${(bytes / 1e9).toFixed(1)} GB` : `${Math.max(1, Math.round(bytes / 1e6))} MB`);
export const copyName = (c: Copy) => [qualityLabel(c.quality) ?? "Unknown quality", c.item.editionTitle ?? c.media.title].filter(Boolean).join(", ");
export const copyDetail = (c: Copy) => [c.quality.remux && "Remux", c.quality.kbps && `${(c.quality.kbps / 1000).toFixed(c.quality.kbps < 10_000 ? 1 : 0)} Mbps`, c.media.Part?.[0]?.size && size(c.media.Part[0].size), c.library].filter(Boolean).join(" · ");

export interface Row extends Hub { keys: string[] }
/** Servers send one "Recently Added" row per library. With several libraries of the same films that's the same row over and over, so they become one. */
export function mergeHubs(hubs: Hub[], unique: (items: Item[]) => Item[]): Row[] {
  const rows: Row[] = [], recent = new Map<string, Row>();
  for (const hub of hubs) {
    const id = hub.hubIdentifier.toLowerCase(), items = hub.Metadata ?? [], keys = hub.key ? [hub.key] : [];
    if (!items.length || !(id.includes("recentlyadded") || /^home\..*\.recent$/.test(id))) { rows.push({ ...hub, Metadata: unique(items), keys }); continue; }
    const kind = items[0]!.type === "movie" ? "films" : "series", row = recent.get(kind);
    if (row) { row.Metadata!.push(...items); row.keys.push(...keys); row.more ||= hub.more; continue; }
    const first = { ...hub, title: `Recently added ${kind}`, Metadata: [...items], keys };
    recent.set(kind, first); rows.push(first);
  }
  for (const row of recent.values()) row.Metadata = unique(row.Metadata!.toSorted((a, b) => (b.addedAt ?? 0) - (a.addedAt ?? 0))).slice(0, 30);
  return rows.filter((r) => r.Metadata!.length);
}
