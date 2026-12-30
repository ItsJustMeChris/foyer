import type { Request } from "../player/source.ts";
import type { Hub, Item, Kind, Media } from "../plex/types.ts";
import type { Filters, MediaProvider, Timeline } from "./provider.ts";

export class KinoError extends Error { constructor(message: string, readonly status: number) { super(message); } }
export async function kinoRequest<T>(action: string, fields: object = {}, signal?: AbortSignal, keepalive = false): Promise<T> {
  const result = await fetch("/api/kino", { method: "POST", headers: { "Content-Type": "application/json" }, body: JSON.stringify({ action, ...fields }), signal, keepalive });
  const body = await result.json();
  if (result.status === 401 && !["device", "poll", "logout", "session"].includes(action) && typeof window !== "undefined") {
    window.dispatchEvent(new Event("foyer:kino-expired"));
  }
  if (!result.ok) throw new KinoError(body.error || "Couldn't reach Kino.watch.", result.status);
  return body;
}

interface FileInfo { codec?: string; w?: number; h?: number; quality?: string; url?: Record<string, string>; urls?: Record<string, string> }
interface Video {
  id?: number; mid?: number; number?: number; title?: string; thumbnail?: string; plot?: string;
  duration?: number; watching?: { status?: number; time?: number }; watched?: number; time?: number; files?: FileInfo[];
}
interface Season { number?: number; title?: string; episodes?: Video[] }
interface Title extends Omit<Video, "duration"> {
  id: number; title: string; year?: number; type: string; imdb?: number; imdb_rating?: number; genres?: { title: string }[];
  posters?: { small?: string; medium?: string; big?: string }; backgrounds?: { big?: string }; background?: string;
  updated_at?: number; updated?: number; created_at?: number; duration?: number | { total?: number; average?: number };
  seasons?: Season[] | number; videos?: Video[];
}
interface Page { items?: Title[]; pagination?: { total?: number } }
function parseKey(key: string) {
  const match = /^kino-(\d+)(?:-s(\d+)(?:-e(\d+))?)?$/.exec(key);
  if (!match) throw new Error("Unknown Kino.watch title.");
  return { id: match[1]!, season: match[2], video: match[3] };
}
function progress(row: Pick<Video, "watching" | "watched" | "time">) {
  const watched = (row.watching?.status ?? row.watched) === 1, time = row.watching?.time ?? row.time;
  return { viewCount: watched ? 1 : undefined, viewOffset: !watched && time ? time * 1000 : undefined };
}
function title(row: Title): Item {
  const key = "kino-" + row.id, show = row.type?.includes("serial") || Array.isArray(row.seasons);
  const [name, originalTitle] = row.title.split(" / "), thumb = row.posters?.big ?? row.posters?.medium ?? row.posters?.small;
  const seconds = typeof row.duration === "number" ? row.duration : show ? row.duration?.average : row.duration?.total;
  return { ratingKey: key, key, guid: "kino://" + row.id, type: show ? "show" : "movie", title: name || row.title, originalTitle,
    librarySectionID: show ? "serial" : "movie", year: row.year, rating: Number(row.imdb_rating) || undefined, summary: row.plot,
    thumb, art: row.backgrounds?.big ?? row.background ?? thumb, addedAt: row.updated_at ?? row.updated ?? row.created_at,
    childCount: Array.isArray(row.seasons) ? row.seasons.length : row.seasons,
    Genre: row.genres?.map((g) => ({ tag: g.title })), Guid: row.imdb ? [{ id: "imdb://tt" + String(row.imdb).padStart(7, "0") }] : [],
    duration: seconds ? seconds * 1000 : undefined, ...progress(row) };
}

function seasons(row: Title) {
  const show = title(row);
  return (Array.isArray(row.seasons) ? row.seasons : []).map((season, i) => {
    const number = season.number ?? i + 1, key = show.key + "-s" + number;
    const item: Item = { key, ratingKey: key, type: "season", title: season.title || "Season " + number, thumb: show.thumb, index: number, parentRatingKey: show.key, parentTitle: show.title, leafCount: season.episodes?.length };
    const episodes = (season.episodes ?? []).map((video, j) => {
      const index = video.number ?? j + 1, episodeKey = key + "-e" + index;
      const episode: Item = { key: episodeKey, ratingKey: episodeKey, type: "episode", title: video.title || "Episode " + index, index, parentIndex: number,
        parentRatingKey: key, grandparentRatingKey: show.key, grandparentTitle: show.title, grandparentThumb: show.thumb, grandparentArt: show.art, seriesGuids: show.Guid,
        thumb: video.thumbnail, summary: video.plot, duration: video.duration ? video.duration * 1000 : undefined, ...progress(video) };
      return { episode, video };
    });
    return { item, episodes };
  });
}

function safeURL(path?: string, image = false) {
  if (!path) return;
  try {
    const url = new URL(path);
    if (image && url.protocol === "http:") url.protocol = "https:";
    if (url.protocol === "https:" && !url.username && !url.password) return url.href;
  } catch { return; }
}
function versions(files: FileInfo[] = []): Media[] {
  return files.flatMap((file, id) => {
    const urls = file.urls ?? file.url, height = file.h ?? (parseInt(file.quality ?? "", 10) || undefined);
    const stream = ["hls", "hls2", "http", "hls4"].find((name) => safeURL(urls?.[name]));
    if (!stream) return [];
    const container = stream === "http" ? "mp4" : "hls";
    return [{ id, videoCodec: file.codec, width: file.w, height, videoResolution: height ? height >= 2160 ? "4k" : String(height) : undefined,
      container, Part: [{ id, key: safeURL(urls?.[stream])!, container, Stream: [] }] }];
  });
}

export class KinoProvider implements MediaProvider {
  readonly provider = "kino";
  readonly name = "Kino.watch";
  readonly id = "kino-watch";
  readonly local = false;
  readonly pageSize = 40;
  async source(request: Request) {
    const url = safeURL(request.item.Media?.[request.media]?.Part?.[0]?.key);
    if (!url) throw new Error("Kino.watch didn’t return a playable stream.");
    return url;
  }
  image(path?: string) { return safeURL(path, true); }
  async sections() { return [{ key: "movie", type: "movie", title: "Films" }, { key: "serial", type: "show", title: "Series" }]; }
  private async shelf(action: string, name: string, fields: object = {}, signal?: AbortSignal): Promise<Hub> {
    const page = await kinoRequest<Page>(action, fields, signal);
    return { hubIdentifier: action + name, title: name, Metadata: (page.items ?? []).map(title) };
  }
  async home() {
    const rows = await Promise.all([this.shelf("fresh","New films",{ section: "movie" }), this.shelf("fresh","New series",{ section: "serial" }), this.shelf("popular","Popular on Kino.watch").catch(() => undefined)]);
    return rows.filter((h): h is Hub => !!h?.Metadata?.length);
  }
  sectionHubs(section: string) { return Promise.all([this.shelf("fresh","Recently added",{ section }), this.shelf("hot","Trending",{ section })]); }
  async continueWatching() {
    const [films, shows] = await Promise.all(["movies","serials"].map(async (action) => (await this.shelf(action, "").catch(() => undefined))?.Metadata ?? []));
    const episodes = await Promise.all((shows ?? []).slice(0,5).map(async (show) => {
      const detail = await this.item(show.key, false).catch(() => undefined);
      return [detail?.OnDeck?.Metadata ?? []].flat();
    }));
    return [...(films ?? []), ...episodes.flat()];
  }
  async search(q: string, signal?: AbortSignal) {
    const results = await this.shelf("search","Results",{ q },signal);
    return ["movie","show"].map((kind) => ({ hubIdentifier: kind, title: kind === "movie" ? "Films" : "Series", Metadata: results.Metadata!.filter((i) => i.type === kind) })).filter((r) => r.Metadata.length);
  }
  async items(section: string, _kind: Kind, query: Filters, start: number, _size: number) {
    const sorts: Record<string,string> = { titleSort: "title", "originallyAvailableAt:desc": "year-", "audienceRating:desc": "rating-" };
    const data = await kinoRequest<Page>("items", { section, page: Math.floor(start / this.pageSize) + 1, sort: sorts[String(query.sort)] ?? "created-" });
    const items = (data.items ?? []).map(title);
    return { items, total: data.pagination?.total ?? start + items.length };
  }
  async related(key: string) {
    const row = await this.shelf("similar","More like this",{ id: parseKey(key).id });
    return row.Metadata?.length ? [row] : [];
  }
  private async detail(key: string, links: boolean) {
    const { id } = parseKey(key), { item } = await kinoRequest<{ item?: Title }>("item", { id, links });
    if (!item || String(item.id) !== id) throw new Error("Kino.watch couldn’t find this title.");
    return item;
  }
  async children(key: string) {
    const rows = seasons(await this.detail(key, false));
    if (!parseKey(key).season) return rows.map(({ item }) => item);
    return rows.find(({ item }) => item.key === key)?.episodes.map(({ episode }) => episode) ?? [];
  }
  async item(key: string, links = true): Promise<Item> {
    const row = await this.detail(key, links);
    let item = title(row), video = row.videos?.[0];
    if (item.type === "show") {
      const all = seasons(row).flatMap((s) => s.episodes);
      if (!parseKey(key).video) {
        const next = all.find((x) => x.episode.viewOffset) ?? all.find((x) => !x.episode.viewCount);
        if (next) item.OnDeck = { Metadata: [next.episode] };
        return item;
      }
      const selected = all.find(({ episode }) => episode.key === key);
      if (!selected) throw new Error("Kino.watch couldn’t find this episode.");
      item = selected.episode; video = selected.video;
    } else if (video) {
      if (video.duration) item.duration = video.duration * 1000;
      Object.assign(item, progress(video));
    }
    item.Media = versions(video?.files);
    const mid = video?.id ?? video?.mid;
    if (links && !item.Media.length && mid) item.Media = versions((await kinoRequest<{ files?: FileInfo[] }>("links",{ mid })).files);
    return item;
  }
  async next(item: Item) {
    if (!item.grandparentRatingKey) return;
    const all = seasons(await this.detail(item.grandparentRatingKey,false)).flatMap((s) => s.episodes);
    const at = all.findIndex(({ episode }) => item.key === episode.key);
    return at < 0 ? undefined : all[at + 1]?.episode;
  }
  async report(item: Item, state: Timeline, ms: number, _session: string, keepalive: boolean) {
    if (state === "buffering" || ms < 1000) return;
    const { id, season, video } = parseKey(item.key);
    await kinoRequest("progress",{ id, season, video: video ?? 1, time: Math.floor(ms / 1000) },undefined,keepalive);
  }
}
