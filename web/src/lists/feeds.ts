import type { ListEntry, ListKind } from "./lists.ts";

// Finds films and series in RSS and Atom feeds, and in the CSV files IMDb and Letterboxd export.
// The Mac app reads them the same way in Feeds.swift; both are checked against shared/fixtures/lists.json.
//
// Feeds come from anywhere and are often not quite XML, so this looks for the few tags it needs
// instead of parsing the document. Nothing from a feed is ever put on the page as HTML.

export const isFeed = (text: string) => /<(rss|feed|rdf:RDF)[\s>]/i.test(text);

export function feedEntries(text: string): ListEntry[] {
  if (!isFeed(text)) return [];
  const starts = [...text.matchAll(/<(?:item|entry)[\s>]/gi)].map((m) => m.index);
  return starts.flatMap((from, n) => {
    const item = text.slice(from, starts[n + 1]), end = item.search(/<\/(?:item|entry)\s*>/i);
    return itemEntries(end < 0 ? item : item.slice(0, end));
  });
}

function itemEntries(xml: string): ListEntry[] {
  let kind = tags("category", xml).map(kindOf).find((k) => k), tmdb: number | undefined;
  const addresses = [...["guid", "id", "link"].flatMap((n) => tags(n, xml)), ...[...xml.matchAll(/<link\s[^>]*?href=["']([^"']+)/g)].map((m) => m[1]!)];
  // Members' diaries also announce their lists, such as "Oscars 2027".
  if (addresses.some((a) => a.startsWith("letterboxd-list-"))) return [];
  let imdb = addresses.map((a) => /tt[0-9]{7,9}/.exec(a)?.[0]).find((id) => id);
  const movie = number(tag("tmdb:movieId", xml)), show = number(tag("tmdb:tvId", xml)), link = /themoviedb\.org\/(movie|tv)\/([0-9]{1,9})/.exec(xml);
  if (movie) [tmdb, kind] = [movie, "movie"];
  else if (show) [tmdb, kind] = [show, "show"];
  else if (link) [tmdb, kind] = [Number(link[2]), link[1] === "tv" ? "show" : "movie"];
  else tmdb = number(/tmdb:\/\/([0-9]{1,9})/.exec(xml)?.[1]);
  const tvdb = number(/tvdb:\/\/([0-9]{1,9})/.exec(xml)?.[1]);
  if (!imdb && !tmdb && !tvdb) {
    const mentioned = [...new Set(xml.match(/tt[0-9]{7,9}/g))];
    // A post about several films.
    if (mentioned.length > 1) return mentioned.map((id) => ({ imdb: id }));
    imdb = mentioned[0];
  }
  const heading = titleAndYear(tag("title", xml) ?? ""), title = tag("letterboxd:filmTitle", xml) ?? heading.title, year = number(tag("letterboxd:filmYear", xml)) ?? heading.year;
  if (heading.isSeries) kind ??= "show";
  // A title alone matches too much, and news items have one too.
  if (!imdb && !tmdb && !tvdb && !(title && year)) return [];
  return [entry({ imdb, tmdb, tvdb, title, year, kind })];
}

/** Leaves out what isn't known. */
const entry = (e: { [K in keyof ListEntry]: ListEntry[K] | undefined }) => Object.fromEntries(Object.entries(e).filter(([, v]) => v)) as ListEntry;
const number = (text?: string) => (text && /^[0-9]{1,9}$/.test(text) ? Number(text) : undefined);
const kindOf = (category: string): ListKind | undefined => (/^(movies?|films?)$/i.test(category) ? "movie" : /^(shows?|tv|series|tv shows?)$/i.test(category) ? "show" : undefined);

/** "Dune (2021)", "Dune, 2021 - ★★★★" and "Blade.Runner.2049.2017.1080p" all name a film and its year. */
function titleAndYear(from: string) {
  let text = from.slice(0, 300), year: number | undefined;
  const episode = /^(.+?)[\s._-]+S[0-9]{1,2}(E[0-9]{1,3})?([\s._-]|$)/i.exec(text);
  if (episode) text = episode[1]!;
  let title = text;
  const bracketed = /^(.+?)\s*[([]((?:19|20)[0-9]{2})([–-][0-9]{0,4})?[)\]]/.exec(text);
  if (bracketed) { title = bracketed[1]!; year = Number(bracketed[2]); }
  else {
    // Some titles have a year in them, so the last one that isn't in the future is the film's.
    const latest = new Date().getFullYear() + 2, last = [...text.matchAll(/[^0-9]((?:19|20)[0-9]{2})(?![0-9xp])/g)].filter((m) => Number(m[1]) <= latest).at(-1);
    if (last) { title = text.slice(0, last.index); year = Number(last[1]); }
  }
  if (!title.includes(" ")) title = title.replace(/[._]/g, " ");
  return { title: title.replace(/^[ ,._–([\n\t-]+|[ ,._–([\n\t-]+$/g, "") || undefined, year, isSeries: !!episode };
}

const tag = (name: string, xml: string) => tags(name, xml)[0];
function tags(name: string, xml: string): string[] {
  const found: string[] = [];
  for (let at = 0; (at = xml.indexOf(`<${name}`, at)) >= 0; ) {
    at += name.length + 1;
    const end = xml.indexOf(">", at);
    // <link href="…"/> has nothing inside.
    if (end < 0 || !/[\s>]/.test(xml[at]!) || xml[end - 1] === "/") continue;
    const close = xml.indexOf(`</${name}`, end);
    if (close < 0) break;
    const text = plain(xml.slice(end + 1, close));
    if (text) found.push(text);
    at = close + name.length + 2;
  }
  return found;
}

function plain(from: string) {
  let text = from.trim();
  if (text.startsWith("<![CDATA[") && text.endsWith("]]>")) text = text.slice(9, -3);
  text = text.replace(/&#(x[0-9a-f]{1,6}|[0-9]{1,7});/gi, (_, code: string) => {
    const value = /^x/i.test(code) ? parseInt(code.slice(1), 16) : Number(code);
    return value > 0x10ffff || (value >= 0xd800 && value <= 0xdfff) ? "" : String.fromCodePoint(value);
  });
  for (const [name, character] of [["&lt;", "<"], ["&gt;", ">"], ["&quot;", '"'], ["&apos;", "'"], ["&amp;", "&"]] as const) text = text.replaceAll(name, character);
  return text.trim();
}

/** Reads exported lists by their column names, such as IMDb's `Const` and Letterboxd's `Name`. */
export function csvEntries(text: string): ListEntry[] {
  const rows = csvRows(text);
  // Letterboxd puts a few lines about the list first.
  const start = rows.findIndex((row) => { const names = row.map((n) => n.toLowerCase()), has = (...any: string[]) => any.some((n) => names.includes(n)); return has("title", "name") && has("const", "year", "imdb_id", "imdbid", "tmdb_id", "tmdbid"); });
  if (start < 0) return [];
  const columns = rows[start]!.map((n) => n.toLowerCase());
  return rows.slice(start + 1).flatMap((row) => {
    const value = (...names: string[]) => { const n = names.find((x) => columns.includes(x)); return (n && row[columns.indexOf(n)]) || undefined; };
    const type = value("title type")?.toLowerCase() ?? "";
    // Single episodes and games are never in a library as themselves.
    if (/episode|game/.test(type)) return [];
    const id = value("const", "imdb_id", "imdbid"), imdb = id && /^tt[0-9]{7,9}$/.test(id) ? id : undefined;
    const tmdb = number(value("tmdb_id", "tmdbid")), title = value("title", "name"), year = number(value("year"));
    return imdb || tmdb || (title && year) ? [entry({ imdb, tmdb, title, year, kind: type.includes("series") ? "show" : type ? "movie" : undefined })] : [];
  });
}

function csvRows(text: string) {
  const rows: string[][] = [];
  let row: string[] = [], field = "", quoted = false;
  const endRow = () => { row.push(field); field = ""; if (row.length > 1 || row[0]) rows.push(row); row = []; };
  for (let i = text.startsWith("\uFEFF") ? 1 : 0; i < text.length; i++) {
    const c = text[i]!;
    if (quoted) { if (c !== '"') field += c; else if (text[i + 1] === '"') { field += c; i++; } else quoted = false; }
    else if (c === '"' && !field) quoted = true;
    else if (c === ",") { row.push(field); field = ""; }
    else if (c === "\n" || c === "\r") endRow();
    else field += c;
  }
  endRow();
  return rows;
}
