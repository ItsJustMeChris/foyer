import type { Item, Marker } from "../plex/types.ts";

export const hasIntro = (item: Item) => !!item.Marker?.some((m) => m.type === "intro" && m.startTimeOffset >= 0 && m.endTimeOffset > m.startTimeOffset);

/** Episodes are addressed by the series ID. Never send an episode's own GUID or a playback URL. */
export function introURL(item: Item, series: Item | undefined, duration: number | undefined): string | undefined {
  if (hasIntro(item) || (item.type !== "episode" && item.type !== "movie")) return;
  const tv = item.type === "episode", season = item.parentIndex, episode = item.index;
  if (tv && (!Number.isSafeInteger(season) || season! < 0 || !Number.isSafeInteger(episode) || episode! <= 0)) return;
  const ids = tv ? item.seriesGuids ?? (series?.type === "show" ? series.Guid : undefined) : item.Guid;
  const order = tv ? ["tvdb", "imdb", "tmdb"] : ["imdb", "tmdb", "tvdb"];
  for (const source of order) {
    const prefix = source + "://";
    const id = ids?.map((g) => g.id).find((v) => v?.startsWith(prefix) &&
      (source === "imdb" ? /^tt\d{7,9}$/ : /^[1-9]\d{0,10}$/).test(v.slice(prefix.length)));
    if (!id) continue;
    const url = new URL("https://api.theintrodb.org/v4/media");
    url.searchParams.set(source + "_id", id.slice(prefix.length));
    if (tv) {
      url.searchParams.set("season", String(season));
      url.searchParams.set("episode", String(episode));
    }
    if (duration && Number.isSafeInteger(duration) && duration >= 300_000 && duration <= 21_600_000)
      url.searchParams.set("duration_ms", String(duration));
    return url.href;
  }
}

export function introMarkers(url: string, response: unknown): Marker[] {
  if (!response || typeof response !== "object") return [];
  const input = new URL(url).searchParams, tv = input.has("episode");
  const body = response as Record<string, unknown>;
  if (body.type !== (tv ? "tv" : "movie") || !Array.isArray(body.intro)) return [];
  if (tv && (body.season !== Number(input.get("season")) || body.episode !== Number(input.get("episode")))) return [];
  if (input.has("tvdb_id") && body.tvdb_id !== Number(input.get("tvdb_id"))) return [];
  const limit = Number(input.get("duration_ms")) || 21_600_000;
  return body.intro.flatMap((interval): Marker[] => {
    const start = interval?.start_ms ?? 0, end = interval?.end_ms;
    if (!Number.isSafeInteger(start) || !Number.isSafeInteger(end) || start < 0 || end <= start || end > limit || end - start > 300_000) return [];
    return [{ type: "intro", startTimeOffset: start, endTimeOffset: end }];
  }).sort((a, b) => a.startTimeOffset - b.startTimeOffset);
}

export async function fetchIntros(url: string, signal: AbortSignal): Promise<Marker[]> {
  const res = await fetch(url, { signal: AbortSignal.any([signal, AbortSignal.timeout(6000)]), credentials: "omit", referrerPolicy: "no-referrer", redirect: "error" });
  if (res.status === 404) return [];
  if (res.status !== 200) throw new Error("TheIntroDB is unavailable.");
  return introMarkers(url, await res.json());
}

export function activeMarker(item: Item, intros: Marker[], ms: number, duration: number) {
  const active = (m: Marker) => m.startTimeOffset >= 0 && m.startTimeOffset <= ms && ms < m.endTimeOffset &&
    (m.type === "intro" ? m.endTimeOffset <= duration : m.type === "credits" && m.endTimeOffset - ms > 1000);
  return item.Marker?.find(active) ?? intros.find(active);
}
