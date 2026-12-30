import { type Cue, loadCues, type Request, sourceURL } from "../player/source.ts";
import type { MediaProvider, Timeline } from "../providers/provider.ts";
import type { Container, FilterValue, Hub, Item, Kind, Section, ServerInfo, Stream, User } from "./types.ts";
import { isPlayable, isVideo } from "./types.ts";

import { call, clientID, identity, PlexError, type Query, withQuery } from "./client.ts";
export { clientID, identity, PlexError, withQuery } from "./client.ts";

// ---- plex.tv ----
const TV = "https://clients.plex.tv/api/v2", DISCOVER = "https://discover.provider.plex.tv";
const tv = async <T>(path: string, token?: string, method = "GET", query: Query = {}) => (await call(withQuery(TV + path, { ...query, ...identity, "X-Plex-Token": token }), "plex.tv", method)).json() as Promise<T>;

export interface Pin { id: number; code: string; authToken: string | null }
export const plexTV = {
  createPin: () => tv<Pin>("/pins", undefined, "POST", { strong: "true" }),
  checkPin: (id: number) => tv<Pin>(`/pins/${id}`),
  authURL: (pin: Pin) => "https://app.plex.tv/auth#" + withQuery("", { clientID, code: pin.code, "context[device][product]": "Foyer" }),
  user: (token: string) => tv<User>("/user", token),
  servers: async (token: string) => (await tv<ServerInfo[]>("/resources", token, "GET", { includeHttps: 1, includeRelay: 1, includeIPv6: 1 })).filter((s) => s.provides.includes("server") && s.accessToken),
  homeUsers: async (token: string) => (await tv<{ users: User[] }>("/home/users", token)).users,
  async switchUser(user: User, pin: string | undefined, token: string) {
    try { return (await tv<{ authToken: string }>(`/home/users/${user.uuid}/switch`, token, "POST", { pin })).authToken; }
    catch (e) { if (e instanceof PlexError && e.status === 401 && user.protected) throw new PlexError("That PIN isn't right."); throw e; }
  },
  watchlist: async (token: string) => ((await (await call(withQuery(`${DISCOVER}/library/sections/watchlist/all`, { includeGuids: 1, sort: "watchlistedAt:desc", "X-Plex-Container-Start": 0, "X-Plex-Container-Size": 200, ...identity, "X-Plex-Token": token }), "plex.tv")).json()) as { MediaContainer: Container }).MediaContainer.Metadata ?? [],
  async setWatchlisted(on: boolean, guid: string, token: string) {
    if (!guid.startsWith("plex://")) throw new PlexError("This title isn't matched on Plex, so it can't go on your watchlist.");
    await call(withQuery(`${DISCOVER}/actions/${on ? "addToWatchlist" : "removeFromWatchlist"}`, { ratingKey: guid.split("/").pop(), ...identity, "X-Plex-Token": token }), "plex.tv", "PUT");
  },
};

// ---- Plex Media Server ----
const typeNumber: Partial<Record<Kind, number>> = { movie: 1, show: 2, season: 3, episode: 4, collection: 18 };
/** Ids reach these paths from the address bar, so keep each one to a single path segment. */
const seg = encodeURIComponent;
const LIBRARY = "com.plexapp.plugins.library";
const full = { includeGuids: 1, includeChapters: 1, includeMarkers: 1, includeExtras: 1, includeOnDeck: 1 };

export class PlexProvider implements MediaProvider {
  readonly provider = "plex";
  readonly pageSize = 90;
  get personal() { return this; }
  get transcode() { return this; }
  async source(request: Request) { return sourceURL(this, request); }
  async cues(stream: Stream, request: Request, found: (cues: Cue[]) => void, signal: AbortSignal) {
    return loadCues(this, stream, request, found, signal);
  }
  stop(session: string) { return this.send("GET", "/video/:/transcode/universal/stop", { session }); }
  thumbnail(part: number, at: number) { return this.url("/library/parts/" + part + "/indexes/sd/" + Math.floor(at) * 1000); }
  async report(item: Item, state: Timeline, time: number, session: string, keepalive: boolean) {
    const url = this.url("/:/timeline", { ratingKey: item.ratingKey, key: '/library/metadata/' + item.ratingKey, state, time, duration: item.duration, "X-Plex-Session-Identifier": session, ...identity });
    await fetch(url, { method: "POST", keepalive, referrerPolicy: "no-referrer" });
  }
  constructor(readonly id: string, readonly name: string, readonly base: string, readonly token: string, readonly local: boolean) {}

  /** Tries every address at once. Local wins, then remote, then relay. */
  static async connect(info: ServerInfo): Promise<PlexProvider> {
    const secure = location.protocol === "https:";
    const options = info.connections.flatMap((c) => {
      const urls = [c.uri];
      // Some routers block plex.direct names, so on plain http also try the bare address.
      if (!secure && c.local && c.address && c.port) urls.push(`http://${c.address.includes(":") ? `[${c.address}]` : c.address}:${c.port}`);
      return urls.filter((u) => !secure || u.startsWith("https:")).map((uri, i) => ({ uri, local: c.local, rank: (c.relay ? 4 : c.local ? 0 : 2) + i }));
    });
    type Hit = (typeof options)[number];
    return new Promise((resolve, reject) => {
      let best: Hit | undefined, left = options.length, timer: ReturnType<typeof setTimeout> | undefined;
      const settle = () => { clearTimeout(timer); best ? resolve(new PlexProvider(info.clientIdentifier, info.name, best.uri.replace(/\/$/, ""), info.accessToken ?? "", best.local)) : reject(new PlexError(`Can't reach ${info.name}. Check that it's running and online.`)); };
      if (!left) return settle();
      for (const option of options) {
        fetch(`${option.uri}/identity`, { headers: { Accept: "application/json" }, signal: AbortSignal.timeout(option.rank >= 4 ? 8000 : 5000) })
          .then((r) => r.json()).then((j) => {
            // Another machine may hold this address now; don't send it our token.
            if (j?.MediaContainer?.machineIdentifier !== info.clientIdentifier) return;
            if (!best || option.rank < best.rank) best = option;
            if (best.rank === 0) settle(); else timer ??= setTimeout(settle, 700);
          }).catch(() => {}).finally(() => { if (--left === 0) settle(); });
      }
    });
  }

  url(path: string, query: Query = {}) { return withQuery(this.base + (path.startsWith("/") ? path : `/${path}`), { ...query, "X-Plex-Token": this.token }); }
  async get(path: string, query: Query = {}, signal?: AbortSignal): Promise<Container> { return (await (await call(this.url(path, { ...query, ...identity }), this.name, "GET", signal)).json()).MediaContainer; }
  async send(method: string, path: string, query: Query = {}) { await call(this.url(path, { ...query, ...identity }), this.name, method); }
  image(path: string | undefined, width: number, height: number, fit = false) {
    return path ? this.url("/photo/:/transcode", { url: path, width, height, minSize: fit ? 0 : 1, upscale: 1, format: fit ? "png" : "jpeg" }) : undefined;
  }

  async sections(): Promise<Section[]> { return ((await this.get("/library/sections")).Directory ?? []).filter((s) => s.type === "movie" || s.type === "show"); }
  async home() { return clean((await this.get("/hubs", { count: 20, includeGuids: 1, excludeContinueWatching: 1 })).Hub); }
  async continueWatching() { const c = await this.get("/hubs/continueWatching", { count: 40, includeGuids: 1 }); return (c.Hub ? c.Hub.flatMap((h) => h.Metadata ?? []) : (c.Metadata ?? [])).filter(isPlayable); }
  async sectionHubs(key: string) { return clean((await this.get(`/hubs/sections/${seg(key)}`, { count: 20 })).Hub); }
  async items(section: string, kind: Kind, query: Query, start: number, size: number) {
    const c = await this.get(`/library/sections/${seg(section)}/all`, { type: typeNumber[kind], ...query, "X-Plex-Container-Start": start, "X-Plex-Container-Size": size });
    return { items: c.Metadata ?? [], total: c.totalSize ?? c.size ?? 0 };
  }
  async filterValues(section: string, filter: string, kind: Kind): Promise<FilterValue[]> { return (await this.get(`/library/sections/${seg(section)}/${seg(filter)}`, { type: typeNumber[kind] })).Directory ?? []; }
  async collections(section: string) { return (await this.get(`/library/sections/${seg(section)}/collections`)).Metadata ?? []; }
  async at(key: string) { return ((await this.get(key, { "X-Plex-Container-Start": 0, "X-Plex-Container-Size": 200 })).Metadata ?? []).filter(isVideo); }
  /** Several rows as one, newest first. */
  async atAll(keys: string[]) { return keys.length === 1 ? this.at(keys[0]!) : (await Promise.all(keys.map((k) => this.at(k)))).flat().sort((a, b) => (b.addedAt ?? 0) - (a.addedAt ?? 0)); }
  /** Everything in any library that is this same title. */
  async sameTitle(guid: string, kind: Kind) { return (await this.get("/library/all", { type: typeNumber[kind], guid })).Metadata ?? []; }
  /** Full details for several items in one request, in the order asked for. */
  async details(keys: string[]) { const found = (await this.get(`/library/metadata/${keys.map(seg).join(",")}`, full)).Metadata ?? []; return keys.flatMap((k) => found.find((i) => i.ratingKey === k) ?? []); }
  async item(key: string) {
    const item = (await this.get(`/library/metadata/${seg(key)}`, full)).Metadata?.[0];
    if (!item) throw new PlexError("That title is no longer in your library.", 404);
    return item;
  }
  async children(key: string) { return (await this.get(`/library/metadata/${seg(key)}/children`)).Metadata ?? []; }
  async related(key: string) { return clean((await this.get(`/library/metadata/${seg(key)}/related`, { count: 20 })).Hub); }
  async collectionItems(key: string) { return (await this.get(`/library/collections/${seg(key)}/items`, { includeGuids: 1 })).Metadata ?? []; }
  async person(id: string) { return ((await this.get(`/library/people/${seg(id)}/media`)).Metadata ?? []).filter((i) => i.type === "movie" || i.type === "show"); }
  async search(query: string, signal?: AbortSignal) {
    const order: Kind[] = ["movie", "show", "episode", "collection"], rank = (h: Hub) => order.indexOf(h.Metadata![0]!.type);
    return clean((await this.get("/hubs/search", { query, limit: 24, includeCollections: 1 }, signal)).Hub).filter((h) => rank(h) >= 0).sort((a, b) => rank(a) - rank(b));
  }
  async playlists() { return (await this.get("/playlists", { playlistType: "video" })).Metadata ?? []; }
  async playlistItems(key: string) { return ((await this.get(`/playlists/${seg(key)}/items`)).Metadata ?? []).filter(isPlayable); }

  setWatched(on: boolean, key: string) { return this.send("PUT", on ? "/:/scrobble" : "/:/unscrobble", { identifier: LIBRARY, key }); }
  removeFromContinueWatching(key: string) { return this.send("PUT", "/actions/removeFromContinueWatching", { ratingKey: key }); }
  selectStreams(part: number, audio?: number, subtitle?: number) { return this.send("PUT", `/library/parts/${seg(part)}`, { audioStreamID: audio, subtitleStreamID: subtitle, allParts: 1 }); }
  /** The episode after this one, crossing season boundaries. */
  async next(item: Item): Promise<Item | undefined> {
    if (item.type !== "episode" || !item.parentRatingKey || !item.grandparentRatingKey) return;
    const episodes = await this.children(item.parentRatingKey), i = episodes.findIndex((e) => e.ratingKey === item.ratingKey);
    if (i >= 0 && episodes[i + 1]) return episodes[i + 1];
    const seasons = (await this.children(item.grandparentRatingKey)).filter((s) => s.type === "season" && (s.index ?? 0) > 0);
    const at = seasons.findIndex((s) => s.ratingKey === item.parentRatingKey), after = at >= 0 ? seasons[at + 1] : undefined;
    return after && (await this.children(after.ratingKey))[0];
  }
}

export { PlexProvider as Server };

function clean(hubs: Hub[] = []): Hub[] {
  return hubs.map((h) => ({ ...h, Metadata: (h.Metadata ?? []).filter(isVideo) })).filter((h) => h.Metadata.length && !/continuewatching|inprogress|ondeck/i.test(h.hubIdentifier));
}
