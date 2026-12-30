import { csvEntries, feedEntries, isFeed } from "./feeds.ts";

export type ListKind = "movie" | "show";
/** One title on somebody's list, before it's matched to the library. */
export interface ListEntry { imdb?: string; tmdb?: number; tvdb?: number; title?: string; year?: number; kind?: ListKind }
export interface Credentials { traktClientID: string; tmdbKey: string; region: string; radarrURL: string; radarrKey: string }
export class ListError extends Error {}

// ---- Where a list address points ----
export interface ListLocation { provider: "imdb" | "mdblist" | "trakt" | "tmdb" | "feed" | "json" | "unsupported"; name: string; fetch?: string; help?: string;
  /** A page the user can export a file from, when Foyer can't read the list itself. */
  exportPage?: string }

const pretty = (slug: string) => slug.split("-").filter(Boolean).map((w) => w[0]!.toUpperCase() + w.slice(1)).join(" ");

/** Accepts the address of a list's web page, as people copy it from the browser. */
export function locate(text: string): ListLocation | undefined {
  let raw = text.trim(), url: URL;
  if (!raw) return;
  if (/^ls\d{1,16}$/.test(raw)) raw = "https://www.imdb.com/list/" + raw;
  if (!raw.includes("://")) raw = `https://${raw}`;
  try { url = new URL(raw); } catch { return; }
  const host = url.hostname.toLowerCase();
  if (!host.includes(".") || !["http:", "https:"].includes(url.protocol)) return;
  const parts = url.pathname.split("/").filter(Boolean), [a = "", b = "", c = "", d = ""] = parts;
  const on = (domain: string) => host === domain || host.endsWith(`.${domain}`);

  if (on("mdblist.com") && parts.length >= 3 && a === "lists") return { provider: "mdblist", name: pretty(c), fetch: `https://mdblist.com/lists/${b}/${c}/json` };
  if (on("trakt.tv")) {
    const at = (name: string, path: string): ListLocation => ({ provider: "trakt", name, fetch: `https://api.trakt.tv${path}` });
    if (a === "users" && c === "lists" && d) return at(pretty(d), `/users/${b}/lists/${d}/items/movie,show`);
    if (a === "users" && (c === "watchlist" || c === "favorites")) return at(`${b}’s ${c}`, `/users/${b}/${c}/movie,show`);
    if (a === "lists" && b) return at(pretty(parts.at(-1)!), `/lists/${parts.at(-1)}/items/movie,show`);
    if (["movies", "shows"].includes(a) && ["trending", "popular", "anticipated"].includes(b)) return at(`${pretty(b)} ${a}`, `/${a}/${b}`);
    return { provider: "unsupported", name: host, help: "That Trakt page isn't a list. Open the list itself and copy its address." };
  }
  const tmdb = on("themoviedb.org") && ["list", "collection"].includes(a) ? /^(\d+)-?(.*)$/.exec(b) : null;
  if (tmdb) return { provider: "tmdb", name: pretty(tmdb[2]!) || `TMDB ${a} ${tmdb[1]}`, fetch: `https://api.themoviedb.org/3/${a}/${tmdb[1]}` };
  if (on("imdb.com")) {
    // Discard localised path prefixes, tracking parameters and fragments before sharing a public ID.
    const path = parts.slice(/^[a-z]{2}(-[a-z]{2})?$/i.test(a) ? 1 : 0).join("/");
    const list = /^list\/(ls\d{1,16})(?:\/export)?$/.exec(path);
    if (list) return { provider: "imdb", name: "IMDb list " + list[1], fetch: "https://www.imdb.com/list/" + list[1] + "/" };
    const user = /^user\/(ur\d{1,16}|p\.[a-zA-Z0-9_-]{1,64})\/watchlist$/.exec(path);
    if (user) return { provider: "imdb", name: "IMDb watchlist " + user[1], fetch: "https://www.imdb.com/" + path + "/" };
    if (path === "chart/top" || path === "chart/toptv") {
      const tv = path === "chart/toptv";
      return { provider: "mdblist", name: tv ? "IMDb Top 250 TV" : "IMDb Top 250 Movies", fetch: "https://mdblist.com/lists/snoak/imdb-top-250-" + (tv ? "shows" : "movies") + "/json" };
    }
    return { provider: "unsupported", name: "IMDb", help: "Paste a public IMDb list or watchlist link." };
  }
  if (on("letterboxd.com")) {
    const own = ["film", "films", "list", "lists", "members", "journal", "search", "about", "settings", "sign-in"];
    if (a && !own.includes(a.toLowerCase()) && (!b || ["rss", "diary", "activity"].includes(b))) return { provider: "feed", name: `${a}’s Letterboxd diary`, fetch: `https://letterboxd.com/${a}/rss/` };
    return { provider: "unsupported", name: "Letterboxd", exportPage: url.href, help: "Letterboxd only publishes a member’s latest diary entries, at letterboxd.com/their-name. For a whole list, export it from Letterboxd and import the file here, or copy it to MDBList." };
  }
  if (host === "rss.plex.tv") return { provider: "feed", name: "Plex watchlist", fetch: url.href };
  const last = parts.at(-1)?.toLowerCase() ?? "";
  return { provider: /\.(rss|xml|atom)$/.test(last) || ["rss", "feed"].includes(last) ? "feed" : "json", name: pretty((parts.at(-1) ?? "").replace(/\.\w+$/, "")) || host, fetch: url.href };
}

// ---- Parsing ----
type Row = Record<string, unknown>;
const isRow = (x: unknown): x is Row => typeof x === "object" && x !== null && !Array.isArray(x);
const kindOf = (v: unknown): ListKind | undefined => (typeof v !== "string" ? undefined : /^movies?$/i.test(v) ? "movie" : /^(shows?|tv|series)$/i.test(v) ? "show" : undefined);

/** Reads MDBList, Trakt, TMDB, Radarr and Sonarr formats, RSS and Atom feeds, and the CSV files
 *  IMDb and Letterboxd export. Anything else is scanned for IMDb ids. */
export function parseList(text: string): ListEntry[] {
  let json: unknown;
  try { json = JSON.parse(text); } catch {
    for (const read of [feedEntries, csvEntries]) { const entries = read(text); if (entries.length) return entries; }
    return [...new Set(text.match(/tt\d{7,9}/g))].map((imdb) => ({ imdb }));
  }
  // MDBList's API splits by kind; the others use a single array.
  const rows = Array.isArray(json) ? json : isRow(json) ? ["movies", "shows", "items", "results", "parts", "titles"].flatMap((k) => (Array.isArray((json as Row)[k]) ? ((json as Row)[k] as unknown[]) : [])) : [];
  return rows.filter(isRow).map(parseEntry).filter((e) => e !== undefined);
}

export function parseEntry(row: Row): ListEntry | undefined {
  const body = isRow(row.movie) ? row.movie : isRow(row.show) ? row.show : row;
  let kind = isRow(row.movie) ? "movie" as const : isRow(row.show) ? "show" as const : kindOf(row.mediatype ?? row.media_type ?? row.type);
  const ids = isRow(body.ids) ? body.ids : {};
  const text = (...keys: string[]) => keys.map((k) => body[k]).find((v): v is string => typeof v === "string" && v !== "");
  const number = (...values: unknown[]) => values.map((v) => (typeof v === "string" && /^\d+$/.test(v) ? Number(v) : v)).find((v): v is number => typeof v === "number" && Number.isInteger(v) && v > 0);
  const released = text("release_date", "first_air_date")?.slice(0, 4);
  const imdb = (typeof ids.imdb === "string" && ids.imdb) || text("imdb_id", "imdbId", "imdb");
  // `id` is the TMDB id on MDBList and TMDB, but an internal row number on Radarr.
  const idIsTMDB = body.mediatype != null || body.release_date != null || body.first_air_date != null;
  const tmdb = number(ids.tmdb, body.tmdb_id, body.tmdbId, body.tmdb, idIsTMDB ? body.id : undefined);
  const tvdb = number(ids.tvdb, body.tvdb_id, body.tvdbId, body.tvdbid, body.tvdb);
  const title = text("title", "name"), year = number(body.year, body.release_year, body.releaseYear, released);
  kind ??= body.first_air_date != null ? "show" : body.release_date != null ? "movie" : tvdb && !tmdb && !imdb ? "show" : undefined;
  if (!imdb && !tmdb && !tvdb && !title) return;
  return { ...(imdb && { imdb }), ...(tmdb && { tmdb }), ...(tvdb && { tvdb }), ...(title && { title }), ...(year && { year }), ...(kind && { kind }) };
}

// ---- Fetching ----
async function get(url: string, headers: Record<string, string> = {}): Promise<Response> {
  const host = new URL(url).hostname;
  let res: Response;
  try { res = await fetch(url, { headers: { Accept: "application/json", ...headers }, signal: AbortSignal.timeout(30_000), referrerPolicy: "no-referrer" }); }
  catch { throw new ListError(`Couldn't reach ${host}.`); }
  if (res.status === 401 || res.status === 403) throw new ListError(`${host} rejected the key. Check it in Settings.`);
  if (res.status === 404) throw new ListError(`${host} has no list at that address, or it's private.`);
  if (!res.ok) throw new ListError(`${host} answered with an error (HTTP ${res.status}).`);
  return res;
}

/** List sites that don't allow browsers go through Foyer's own server. */
async function viaServer(request: { url: string } | { imdb: string }) {
  const res = await fetch("/api/list", { method: "POST", headers: { "Content-Type": "application/json" }, body: JSON.stringify(request) }).catch(() => undefined);
  const body = (await res?.json().catch(() => undefined)) as { status: number; body: string; error?: string } | undefined;
  if (!body) throw new ListError("Foyer's own server isn't answering, so lists can't load. Is this page served by `npm start`?");
  if (body.error) throw new ListError(body.error);
  return body;
}

export async function fetchEntries(list: ListLocation, keys: Credentials): Promise<ListEntry[]> {
  if (!list.fetch) throw new ListError(list.help ?? "That address isn't a list Foyer can read.");
  if (list.provider === "imdb") return imdbEntries(list.fetch);
  if (list.provider === "trakt") return trakt(list.fetch, keys);
  if (list.provider === "tmdb") {
    if (!keys.tmdbKey) throw new ListError("TMDB lists need a free TMDB key. Add one in Settings.");
    return tmdb(list.fetch, {}, 20, keys);
  }
  const { status, body: text } = await viaServer({ url: list.fetch }), host = new URL(list.fetch).hostname;
  if (status === 404) throw new ListError(host + " has no list at that address, or it's private.");
  if (status >= 400) throw new ListError(host + " answered with an error (HTTP " + status + ").");
  const entries = parseList(text);
  if (!entries.length) throw new ListError(isFeed(text) ? "That feed gives neither film ids nor years, so its titles can’t be matched to your library." : "No titles found at that address.");
  return entries;
}

// Watcharr's preview is only a sample. Read the combined feed in list order, including series.
async function imdbEntries(imdb: string): Promise<ListEntry[]> {
  const unavailable = new ListError("Couldn't load the IMDb list. Check that it's public or import its CSV.");
  const object = (body: string) => {
    try { const value: unknown = JSON.parse(body); return isRow(value) ? value : undefined; }
    catch { return undefined; }
  };
  const setup = await viaServer({ imdb });
  if (setup.status < 200 || setup.status >= 300) throw unavailable;
  const feed = object(setup.body);
  if (!feed || feed.status === "error" || typeof feed.combinedRoutePath !== "string" ||
      !/^\/all\/(l\/ls\d{1,16}|p\/(ur\d{1,16}|p\.[a-zA-Z0-9_-]{1,64}))$/.test(feed.combinedRoutePath)) throw unavailable;
  const host = "https://watcharr.lunarwerx.com", url = host + feed.combinedRoutePath;
  // A ready feed may still be refreshing. Give it a minute before caching the last snapshot.
  const poll = typeof feed.slug === "string" && /^[a-zA-Z0-9_-]{1,64}$/.test(feed.slug) ? host + "/api/feeds/" + feed.slug : undefined;
  let syncing = feed.syncing === true;
  for (let attempt = 0; attempt <= 12; attempt++) {
    if (attempt > 0) await new Promise((done) => setTimeout(done, 10_000));
    if (syncing && poll && attempt < (feed.status === "ready" ? 6 : 12)) {
      if (!attempt) continue;
      const progress = await viaServer({ url: poll }).catch(() => undefined);
      const state = progress?.status === 200 ? object(progress.body) : undefined;
      if (state?.status === "error") throw unavailable;
      syncing = state?.syncing === true;
      if (syncing) continue;
    }
    const { status, body } = await viaServer({ url });
    if (status === 202 || status === 503) continue;
    if (status !== 200) throw unavailable;
    const doc = object(body);
    if (!Array.isArray(doc?.titles)) throw unavailable;
    const entries = imdbTitles(doc.titles);
    if (!entries.length) throw new ListError("No films or series found on this IMDb list.");
    return entries;
  }
  throw new ListError("Watcharr is still preparing this IMDb list. Refresh lists in a few minutes.");
}

function imdbTitles(titles: unknown[]): ListEntry[] {
  const seen = new Set<string>();
  return titles.filter(isRow).flatMap((row) => {
    const id = row.imdbId;
    if (typeof id !== "string" || !/^tt\d{7,9}$/.test(id) || seen.has(id)) return [];
    if (row.app !== "radarr" && row.app !== "sonarr") return [];
    seen.add(id);
    return [{ ...parseEntry(row), imdb: id, kind: row.app === "sonarr" ? "show" as const : "movie" as const }];
  });
}

async function trakt(url: string, keys: Credentials) {
  if (!keys.traktClientID) throw new ListError("Trakt needs a client ID. Add yours in Settings, or mirror the list on MDBList, which needs no key.");
  const all: ListEntry[] = [];
  // Trending and popular run to thousands of pages; the first few hundred titles are plenty.
  for (let page = 1, pages = 1; page <= Math.min(pages, 8); page++) {
    const res = await get(`${url}?page=${page}&limit=250`, { "trakt-api-version": "2", "trakt-api-key": keys.traktClientID });
    all.push(...parseList(await res.text()));
    pages = Number(res.headers.get("X-Pagination-Page-Count") ?? 1);
  }
  return all;
}

async function tmdb(url: string, query: Record<string, string>, maxPages: number, keys: Credentials) {
  // TMDB issues short v3 keys (query) and long v4 tokens (header). Accept either.
  const token = keys.tmdbKey.length > 40, headers: Record<string, string> = token ? { Authorization: `Bearer ${keys.tmdbKey}` } : {};
  const load = async (page: number) => {
    const text = await (await get(`${url}?${new URLSearchParams({ ...query, ...(token ? {} : { api_key: keys.tmdbKey }), page: String(page) })}`, headers)).text();
    return { entries: parseList(text), total: Number((JSON.parse(text) as Row).total_pages ?? 1) };
  };
  const first = await load(1), last = Math.min(first.total, maxPages), all = first.entries;
  for (let from = 2; from <= last; from += 8) all.push(...(await Promise.all(Array.from({ length: Math.min(8, last - from + 1) }, (_, i) => load(from + i)))).flatMap((p) => p.entries));
  return all;
}

/** Everything a streaming service carries in the user's region, most popular first. */
export async function tmdbProvider(provider: number, keys: Credentials) {
  if (!keys.tmdbKey) return [];
  const query = { with_watch_providers: String(provider), watch_region: keys.region, with_watch_monetization_types: "flatrate", sort_by: "popularity.desc" };
  return (await Promise.all(["movie", "tv"].map((t) => tmdb(`https://api.themoviedb.org/3/discover/${t}`, query, 100, keys)))).flat();
}

// ---- Radarr. It allows browsers, so this goes straight from the page to the user's own server. ----
async function radarr(path: string, keys: Credentials): Promise<Row[]> {
  if (!keys.radarrURL || !keys.radarrKey) throw new ListError("Add your Radarr address and API key in Settings.");
  const base = keys.radarrURL.replace(/\/+$/, "");
  if (!URL.canParse(base)) throw new ListError("That Radarr address isn't valid.");
  if (location.protocol === "https:" && base.startsWith("http:")) throw new ListError("Browsers block an http Radarr address from an https page. Open Foyer over http, or put Radarr behind https.");
  const rows: unknown = await (await get(`${base}/api/v3/${path}`, { "X-Api-Key": keys.radarrKey })).json().catch(() => undefined);
  if (!Array.isArray(rows)) throw new ListError("That address didn't answer like Radarr.");
  return rows.filter(isRow);
}
export const radarrLists = async (keys: Credentials) => (await radarr("importlist", keys)).map((r) => ({ id: Number(r.id), name: String(r.name) }));
export const radarrEntries = async (listID: number, keys: Credentials) =>
  (await radarr("importlist/movie", keys)).filter((r) => Array.isArray(r.lists) && r.lists.includes(listID)).map(parseEntry).filter((e) => e !== undefined).map((e): ListEntry => ({ ...e, kind: "movie" }));
