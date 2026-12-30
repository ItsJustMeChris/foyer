// A small stand-in for Plex Media Server, for developing Foyer without an account.
// It implements only what Foyer calls. Token: "demo".
import { createReadStream, existsSync, readFileSync, statSync } from "node:fs";
import { createServer } from "node:http";
import { backdrop, hash, logo, paletteFor, poster } from "./art.mjs";

const PORT = Number(process.env.PORT ?? 32499), HOST = process.env.HOST ?? "127.0.0.1";
const media = new URL(".cache/media/", import.meta.url).pathname, MINUTE = 60_000, CLIP = 180_000;
if (!existsSync(media + "sample.mkv")) { console.error("Run `npm run prepare-media` first."); process.exit(1); }

const genrePool = ["Drama", "Thriller", "Comedy", "Science Fiction", "Adventure", "Crime", "Animation", "Fantasy", "Mystery", "Documentary", "Romance", "Action"];
const people = ["Mara Ellison", "Tobias Renn", "Ines Okafor", "Julian Voss", "Priya Raman", "Caleb Strand", "Noor Haddad", "Elio Marchetti", "Freya Lindqvist", "Sam Whitlock", "Yuki Tanabe", "Rosa Delgado"];
const summaries = [
  "A decision made in a hurry follows everyone involved for years, and the people they were trying to protect end up paying for it first.",
  "Two strangers with the same secret meet by accident, and neither can afford for the other to talk.",
  "When the only road out of town washes away, old arguments come back with nowhere left to go.",
  "She came home for a weekend. The house had been waiting a good deal longer than that.",
  "An expert at disappearing is asked to find someone who learned the trick from her.",
];
const items = new Map(), now = Math.floor(Date.now() / 1000), DAY = 86400;
const pick = (seed, pool, n) => Array.from({ length: n }, (_, i) => pool[(hash(seed + i) + i * 5) % pool.length]).filter((x, i, a) => a.indexOf(x) === i);
const colors = (t) => { const [a, b, c] = paletteFor(t); return { topLeft: a.slice(1), topRight: b.slice(1), bottomRight: c.slice(1), bottomLeft: a.slice(1) }; };
const stream = (id, streamType, extra) => ({ id, streamType, index: id % 10, ...extra });
const hasHDR = existsSync(media + "sample-hdr.mkv");
/** `copy` describes a second copy in one of the 4K libraries. */
function mediaFor(id, mp4, copy) {
  const n = Number(id) * 10, hdr = copy && hasHDR, file = hdr ? "sample-hdr.mkv" : mp4 ? "sample.mp4" : "sample.mkv";
  if (hdr) return [{ id: n, duration: 60_000, bitrate: copy.bitrate, width: 3840, height: 1600, videoResolution: "4k", videoCodec: "hevc", audioCodec: copy.audio, audioChannels: 8, container: "mkv",
    Part: [{ id: n, key: `/library/parts/${n}/${id}/${file}`, duration: 60_000, file: `/media/${copy.library}/${file}`, size: statSync(media + file).size, container: "mkv", Stream: [
      stream(n, 1, { codec: "hevc", width: 3840, height: 1600, bitDepth: 10, colorTrc: "smpte2084", displayTitle: "4K (HEVC Main 10 HDR)", ...(copy.dovi ? { DOVIPresent: true } : {}) }), stream(n + 1, 2, { codec: "aac", channels: 2, language: "English", languageTag: "en", displayTitle: "English (AAC Stereo)", selected: true })] }] }];
  const streams = [stream(n, 1, { codec: "h264", width: 1280, height: 720, displayTitle: "720p (H.264)", ...(hash(id) % 3 ? {} : { DOVIPresent: true }) }),
    stream(n + 1, 2, { codec: "aac", channels: 2, language: "English", languageTag: "en", displayTitle: "English (AAC Stereo)", selected: true })];
  if (!mp4) streams.push(stream(n + 2, 2, { codec: "ac3", channels: 1, language: "Español", languageTag: "es", displayTitle: "Español (AC3 Mono)", title: "Doblaje" }),
    stream(n + 3, 3, { codec: "srt", language: "English", languageTag: "en", displayTitle: "English (SRT)" }), stream(n + 4, 3, { codec: "srt", language: "Español", languageTag: "es", displayTitle: "Español (SRT)" }));
  streams.push(stream(n + 5, 3, { codec: "srt", language: "English", languageTag: "en", displayTitle: "English SDH (SRT External)", key: `/library/streams/${n + 5}` }));
  return [{ id: n, duration: CLIP, bitrate: 2200, width: 1280, height: 720, videoResolution: hash(id) % 3 ? "1080" : "4k", videoCodec: hash(id) % 3 ? "h264" : "hevc", audioCodec: mp4 ? "aac" : "truehd", audioChannels: mp4 ? 2 : 8, container: mp4 ? "mp4" : "mkv",
    Part: [{ id: n, key: `/library/parts/${n}/${id}/${file}`, duration: CLIP, file: `/media/${file}`, size: statSync(media + file).size, container: mp4 ? "mp4" : "mkv", indexes: "sd", Stream: streams }] }];
}
const chapters = [0, 45, 90, 150].map((s, i, a) => ({ index: i + 1, tag: ["Opening", "The middle", "The turn", "Credits"][i], startTimeOffset: s * 1000, endTimeOffset: (a[i + 1] ?? 180) * 1000 }));
const markers = [{ type: "intro", startTimeOffset: 10_000, endTimeOffset: 40_000 }, { type: "credits", startTimeOffset: 150_000, endTimeOffset: 180_000, final: true }];
const add = (x) => { items.set(x.ratingKey, x); return x; };

let next = 100;
JSON.parse(readFileSync(new URL("library.json", import.meta.url))).forEach((e, i) => {
  const id = String(next++), h = hash(e.title), show = e.type === "show";
  const base = add({ ratingKey: id, key: `/library/metadata/${id}${show ? "/children" : ""}`, guid: `plex://${e.type}/${id}`, type: e.type, title: e.title, year: e.year, ...(e.studio ? { studio: e.studio } : {}),
    summary: summaries[h % summaries.length], tagline: h % 2 ? "Nothing stays buried." : undefined, contentRating: ["PG", "PG-13", "R", "TV-MA", "TV-14"][h % 5], rating: 6 + (h % 38) / 10, audienceRating: 6 + (h % 35) / 10,
    originallyAvailableAt: `${e.year}-0${(h % 9) + 1}-1${h % 9}`, addedAt: now - ((h % 200) * DAY), duration: (show ? 45 : 95 + (h % 60)) * MINUTE, thumb: `/art/poster/${id}`, art: `/art/backdrop/${id}`, librarySectionID: show ? 2 : 1,
    Guid: [{ id: `imdb://${e.imdb}` }, { id: `tmdb://${e.tmdb}` }, ...(e.tvdb ? [{ id: `tvdb://${e.tvdb}` }] : [])], Genre: pick(e.title, genrePool, 3).map((tag) => ({ tag, id: genrePool.indexOf(tag) + 1 })),
    Director: [{ id: h % 12, tag: people[h % 12] }], Role: pick(e.title + "r", people, 6).map((tag, j) => ({ id: people.indexOf(tag), tag, role: ["Alex", "The Stranger", "Detective Moss", "June", "Father", "Ada"][j] })),
    Image: [{ type: "background", url: `/art/backdrop/${id}` }, ...(h % 2 ? [{ type: "clearLogo", url: `/art/logo/${id}` }] : [])], UltraBlurColors: colors(e.title) });
  if (!show) { Object.assign(base, { duration: CLIP, Media: mediaFor(id, i % 2 === 0), Chapter: chapters, Marker: markers.slice(1) }); if (h % 5 === 0) base.viewCount = 1; if (h % 17 === 0) base.viewOffset = 60_000 + (h % 60_000); return; }
  const seasons = 1 + (h % 3); base.childCount = seasons; base.leafCount = seasons * 6; base.viewedLeafCount = 0; base.kids = [];
  for (let s = 1; s <= seasons; s++) {
    const sid = String(next++), season = add({ ratingKey: sid, key: `/library/metadata/${sid}/children`, type: "season", title: `Season ${s}`, index: s, parentRatingKey: id, parentTitle: e.title, leafCount: 6, viewedLeafCount: 0, thumb: base.thumb, art: base.art, kids: [] });
    base.kids.push(season);
    for (let n = 1; n <= 6; n++) {
      const eid = String(next++), name = ["Pilot", "The Long Way Down", "Salt", "What We Owe", "Interval", "Home Again"][n - 1];
      season.kids.push(add({ ratingKey: eid, key: `/library/metadata/${eid}`, type: "episode", guid: `plex://episode/${eid}`, title: name, index: n, parentIndex: s, parentRatingKey: sid, grandparentRatingKey: id, parentTitle: season.title, grandparentTitle: e.title, summary: summaries[hash(eid) % summaries.length],
        thumb: `/art/still/${eid}`, art: base.art, grandparentThumb: base.thumb, grandparentArt: base.art, duration: CLIP, addedAt: base.addedAt, originallyAvailableAt: `${e.year}-0${n}-0${n}`, contentRating: base.contentRating, librarySectionID: 2, UltraBlurColors: base.UltraBlurColors, Media: mediaFor(eid, n % 2 === 0), Chapter: chapters, Marker: markers }));
    }
  }
  if (h % 9 === 0) base.kids[0].kids[1].viewOffset = 75_000;
});

// The same films again in separate 4K libraries, the way many people keep them. Copies share a guid.
const copies = [["3", "Movies - 4K", 60, { bitrate: 24_000, audio: "eac3" }], ["4", "Movies - 4K DolbyVision", 40, { bitrate: 22_000, audio: "eac3", dovi: true }], ["5", "Movies - 4K Remux", 25, { bitrate: 71_000, audio: "truehd" }]];
const films = [...items.values()].filter((x) => x.type === "movie");
for (const [section, library, count, copy] of copies) films.slice(0, count).forEach((f, i) => {
  const id = String(Number(section) * 10_000 + i);
  add({ ...f, ratingKey: id, key: `/library/metadata/${id}`, librarySectionID: Number(section), librarySectionTitle: library, Media: mediaFor(id, false, { ...copy, library }) });
});

const all = (type) => [...items.values()].filter((x) => x.type === type);
const strip = ({ kids, ...x }) => x, brief = ({ kids, Chapter, Marker, ...x }) => x;
const recount = (e) => { const s = items.get(e.parentRatingKey), show = items.get(e.grandparentRatingKey); if (!s) return; s.viewedLeafCount = s.kids.filter((k) => k.viewCount).length; show.viewedLeafCount = show.kids.reduce((n, k) => n + k.viewedLeafCount, 0); };
const collections = [["9001", "Neon Nights", 3], ["9002", "Slow Sundays", 5], ["9003", "Heist Club", 7]].map(([id, title, mod]) => ({ ratingKey: id, key: `/library/collections/${id}/items`, type: "collection", title, childCount: 0, thumb: `/art/poster/${id}`, art: `/art/backdrop/${id}`, members: () => all("movie").filter((m) => hash(m.title) % 11 === mod) }));
collections.forEach((c) => { c.childCount = c.members().length; items.set(c.ratingKey, c); });
const playlists = [{ ratingKey: "9100", key: "/playlists/9100/items", type: "playlist", title: "Friday night", playlistType: "video", smart: false, thumb: "/art/poster/9100", entries: all("movie").slice(3, 9).map((m) => m.ratingKey) }];
playlists.forEach((p) => items.set(p.ratingKey, p));
const hub = (hubIdentifier, title, type, list, key) => ({ hubIdentifier, title, type, key, more: list.length > 20, size: Math.min(20, list.length), Metadata: list.slice(0, 20).map(brief) });
const recent = (t, section) => all(t).filter((x) => !section || x.librarySectionID === section).sort((a, b) => b.addedAt - a.addedAt);
const inProgress = () => [...items.values()].filter((x) => x.viewOffset && (x.type === "movie" || x.type === "episode")).sort((a, b) => (b.lastViewedAt ?? 0) - (a.lastViewedAt ?? 0));

let chosen = 0;
const SLOW = Number(process.env.SLOW ?? 0);
/** HUBS=slow, fail or empty shows how a library's Browse tab copes. Change it while running with /demo/hubs?slow */
let hubs = process.env.HUBS ?? "";
/** CLIPS=/folder and /demo/clip?wide.mkv,3840,2160 play one of your own test files in place of every film. */
const CLIPS = process.env.CLIPS;
const denyConversion = process.env.DEMO_NO_TRANSCODE === "1";
const playbackCounts = { partReads: 0, decisions: 0, transcodes: 0 };
let clip;
const cors = { "Access-Control-Allow-Origin": "*", "Access-Control-Allow-Headers": "*", "Access-Control-Allow-Methods": "*", "Access-Control-Expose-Headers": "*" };
const cache = new Map();
createServer(async (req, res) => {
  const url = new URL(req.url, "http://x"), p = url.pathname, q = url.searchParams;
  const send = (body, status = 200) => { res.writeHead(status, { ...cors, "Content-Type": "application/json" }); res.end(JSON.stringify(body)); };
  const box = (x) => send({ MediaContainer: { size: (x.Metadata ?? x.Hub ?? x.Directory ?? []).length, ...x } });
  const page = (list) => { const s = Number(q.get("X-Plex-Container-Start") ?? 0), n = Number(q.get("X-Plex-Container-Size") ?? 1e6); box({ totalSize: list.length, offset: s, Metadata: list.slice(s, s + n).map(brief) }); };
  const file = (path, type) => { const { size } = statSync(path), m = /bytes=(\d+)-(\d*)/.exec(req.headers.range ?? ""); const a = m ? Number(m[1]) : 0, b = m?.[2] ? Number(m[2]) : size - 1;
    res.writeHead(m ? 206 : 200, { ...cors, "Content-Type": type, "Accept-Ranges": "bytes", "Content-Length": b - a + 1, ...(m ? { "Content-Range": `bytes ${a}-${b}/${size}` } : {}) }); req.method === "HEAD" ? res.end() : createReadStream(path, { start: a, end: b }).pipe(res); };
  const image = async (path, w, h) => { const [, kind, id] = /\/art\/(\w+)\/(\d+)/.exec(path) ?? []; const x = items.get(id); if (!x) return send({}, 404);
    const key = `${kind}${id}${w}x${h}`; if (!cache.has(key)) cache.set(key, kind === "poster" ? poster(x.title, w, h) : kind === "logo" ? logo(x.title, w, h) : backdrop(kind === "still" ? x.grandparentTitle + x.title : x.title, w, h));
    res.writeHead(200, { ...cors, "Content-Type": kind === "logo" ? "image/png" : "image/jpeg", "Cache-Control": "max-age=86400" }); res.end(await cache.get(key)); };
  try {
    if (req.method === "OPTIONS") { res.writeHead(200, cors); return res.end(); }
    if (p === "/identity") return box({ machineIdentifier: "foyer-demo", version: "1.43.0" });
    if ((q.get("X-Plex-Token") ?? req.headers["x-plex-token"]) !== "demo" && !p.startsWith("/hls/")) return send({}, 401);
    if (p === "/demo/playback-stats") return send(playbackCounts);
    if (req.method === "GET" && /^\/library\/parts\/\d+\/\d+\//.test(p)) playbackCounts.partReads++;
    if (p === "/video/:/transcode/universal/decision") {
      playbackCounts.decisions++;
      if (denyConversion) return box({generalDecisionCode: 4005, generalDecisionText: "Video conversion is disabled on this demo server."});
    }
    if (p === "/video/:/transcode/universal/start.m3u8") {
      playbackCounts.transcodes++;
      if (denyConversion) return send({},503);
    }
    if (p === "/demo/clip" && CLIPS) { const [name, width, height] = url.search.slice(1).split(","); clip = /^[\w-]+\.\w+$/.test(name) ? { name, width: Number(width), height: Number(height) } : undefined; return box({}); }
    if (p === "/demo/hubs") { hubs = url.search.slice(1); return box({}); }
    let m;
    if (p === "/photo/:/transcode") return await image(q.get("url"), Math.min(1920, Number(q.get("width"))), Math.min(1920, Number(q.get("height"))));
    if (p === "/library/sections") return box({ Directory: [{ key: "1", type: "movie", title: "Movies", uuid: "m", contentChangedAt: 1 }, { key: "2", type: "show", title: "TV Shows", uuid: "s", contentChangedAt: 1 }, ...copies.map(([key, title]) => ({ key, type: "movie", title, uuid: key, contentChangedAt: 1 }))] });
    if (p === "/hubs") return box({ Hub: [hub("home.movies.recent", "Recently added films", "movie", recent("movie"), "/library/sections/1/all?type=1&sort=addedAt:desc"), ...copies.map(([key, title]) => hub(`movie.recentlyadded.${key}`, `Recently Added in ${title}`, "movie", recent("movie", Number(key)), `/library/sections/${key}/all?type=1&sort=addedAt:desc`)), hub("home.television.recent", "Recently added series", "show", recent("show"), "/library/sections/2/all?type=2&sort=addedAt:desc"), hub("movie.collections", "Collections", "collection", collections)] });
    if (p === "/hubs/continueWatching") return box({ Hub: [hub("home.continue", "Continue Watching", "mixed", inProgress())] });
    if ((m = /^\/hubs\/sections\/(\d)$/.exec(p))) { if (hubs === "slow") await new Promise((r) => setTimeout(r, 6000)); if (hubs === "fail") return send({}, 500); if (hubs === "empty") return box({ Hub: [] }); const t = m[1] === "2" ? "show" : "movie"; return box({ Hub: [hub("recent", "Recently added", t, recent(t, Number(m[1]))), ...["Drama", "Science Fiction", "Comedy"].map((g) => hub("genre." + g, `More in ${g}`, t, recent(t, Number(m[1])).filter((x) => x.Genre.some((y) => y.tag === g))))] }); }
    if (p === "/hubs/search") { if (SLOW) await new Promise((r) => setTimeout(r, SLOW)); const s = q.get("query").toLowerCase(); return box({ Hub: ["movie", "show", "episode"].map((t) => hub(t, { movie: "Films", show: "Series", episode: "Episodes" }[t], t, all(t).filter((x) => x.title.toLowerCase().includes(s)))) }); }
    if ((m = /^\/library\/sections\/(\d)\/all$/.exec(p))) {
      let list = recent(m[1] === "2" ? "show" : "movie", Number(m[1]));
      const g = q.get("genre"); if (g) list = list.filter((x) => x.Genre.some((y) => String(y.id) === g));
      if (q.get("unwatched") === "1") list = list.filter((x) => !x.viewCount); if (q.get("year")) list = list.filter((x) => String(x.year) === q.get("year"));
      const [f, dir] = (q.get("sort") ?? "titleSort").split(":"), k = f === "titleSort" ? "title" : f; list.sort((a, b) => (a[k] > b[k] ? 1 : a[k] < b[k] ? -1 : 0) * (dir === "desc" ? -1 : 1)); return page(list);
    }
    if (p === "/library/all") return page([...items.values()].filter((x) => x.guid && x.guid === q.get("guid")));
    if (/\/genre$/.test(p)) return box({ Directory: genrePool.map((t, i) => ({ key: String(i + 1), title: t })) });
    if (/\/year$/.test(p)) return box({ Directory: [...new Set(all(p.includes("/1/") ? "movie" : "show").map((x) => x.year))].sort((a, b) => b - a).map((y) => ({ key: String(y), title: String(y) })) });
    if (/^\/library\/sections\/\d\/collections$/.test(p)) return box({ Metadata: p.includes("/1/") ? collections : [] });
    if ((m = /^\/library\/collections\/(\d+)\/items$/.exec(p))) return box({ Metadata: items.get(m[1]).members().map(brief) });
    if ((m = /^\/library\/people\/(\d+)\/media$/.exec(p))) return box({ Metadata: [...all("movie"), ...all("show")].filter((x) => [...x.Role, ...x.Director].some((r) => r.tag === people[m[1]])).map(brief) });
    if ((m = /^\/library\/metadata\/(\d+)\/children$/.exec(p))) return box({ Metadata: (items.get(m[1])?.kids ?? []).map(brief) });
    if ((m = /^\/library\/metadata\/(\d+)\/related$/.exec(p))) { const x = items.get(m[1]), g = x.Genre?.[0]?.tag; return box({ Hub: g ? [hub("related.genre", `More ${g.toLowerCase()}`, x.type, all(x.type).filter((y) => y !== x && y.Genre.some((z) => z.tag === g)))] : [] }); }
    if ((m = /^\/library\/metadata\/(\d+(?:,\d+)+)$/.exec(p))) return box({ Metadata: m[1].split(",").flatMap((id) => items.has(id) ? [strip(items.get(id))] : []) });
    if ((m = /^\/library\/metadata\/(\d+)$/.exec(p))) { const x = items.get(m[1]); if (!x) return send({}, 404); const deck = x.type === "show" ? x.kids.flatMap((s) => s.kids).find((e) => e.viewOffset) ?? x.kids.flatMap((s) => s.kids).find((e) => !e.viewCount) : null; return box({ Metadata: [{ ...strip(x), ...(deck ? { OnDeck: { Metadata: strip(deck) ? [brief(deck)] : [] } } : {}) }] }); }
    if (p === "/playlists") { if (req.method === "POST") { const id = String(9100 + playlists.length); const pl = { ...playlists[0], ratingKey: id, key: `/playlists/${id}/items`, title: q.get("title"), thumb: `/art/poster/${id}`, entries: q.get("uri").split("/").pop().split(",") }; playlists.push(pl); items.set(id, pl); } return box({ Metadata: playlists.map(({ entries, ...x }) => ({ ...x, leafCount: entries.length })) }); }
    if ((m = /^\/playlists\/(\d+)\/items$/.exec(p))) { const pl = items.get(m[1]); if (req.method === "PUT") pl.entries.push(...q.get("uri").split("/").pop().split(",")); return box({ Metadata: pl.entries.map((k, i) => ({ ...brief(items.get(k)), playlistItemID: i + 1 })) }); }
    if (p === "/:/scrobble" || p === "/:/unscrobble") { const x = items.get(q.get("key")), on = p === "/:/scrobble"; const leaves = x.kids ? x.kids.flatMap((k) => k.kids ?? [k]) : [x]; leaves.forEach((l) => { l.viewCount = on ? 1 : 0; delete l.viewOffset; recount(l); }); return box({}); }
    if (p === "/:/timeline") { const x = items.get(q.get("ratingKey")), t = Number(q.get("time")); if (x) { x.lastViewedAt = Math.floor(Date.now() / 1000); if (t > CLIP * 0.9) { x.viewCount = 1; delete x.viewOffset; recount(x); } else if (t > 5000) x.viewOffset = t; } if (process.env.VERBOSE) console.log("timeline", x?.title, q.get("state"), t); return box({}); }
    if (p === "/actions/removeFromContinueWatching") { delete items.get(q.get("ratingKey"))?.viewOffset; return box({}); }
    if (req.method === "PUT" && /^\/library\/parts\/\d+$/.test(p) && q.get("subtitleStreamID")) chosen = Number(q.get("subtitleStreamID"));
    if (p === "/:/rate" || (req.method === "PUT" && /^\/library\/parts\/\d+$/.test(p))) return box({});
    if (p === "/video/:/transcode/universal/decision") return box({ generalDecisionCode: 1001, generalDecisionText: "Direct play not available; Conversion OK.", transcodeDecisionCode: 1001 });
    if (p === "/video/:/transcode/universal/start.m3u8") { res.writeHead(200, { ...cors, "Content-Type": "application/vnd.apple.mpegurl" }); return res.end(`#EXTM3U\n#EXT-X-STREAM-INF:BANDWIDTH=2200000,RESOLUTION=1280x720\n/hls/index.m3u8\n`); }
    if (p === "/subtitles/:/transcode/universal/start" || p === "/video/:/transcode/universal/subtitles") { res.writeHead(200, { ...cors, "Content-Type": "text/plain" }); return res.end(readFileSync(media + (chosen % 10 === 4 ? "es.srt" : "en.srt"))); }
    if (p.startsWith("/video/:/transcode/")) return box({});
    if ((m = /^\/hls\/([\w.]+)$/.exec(p))) return file(media + "hls/" + m[1], m[1].endsWith("ts") ? "video/mp2t" : "application/vnd.apple.mpegurl");
    if (/^\/library\/streams\/\d+(\.\w+)?$/.test(p)) { const srt = readFileSync(media + "en.srt", "utf8"), vtt = q.get("format") === "webvtt" || p.endsWith("vtt"); res.writeHead(200, { ...cors, "Content-Type": vtt ? "text/vtt" : "text/plain" }); return res.end(vtt ? "WEBVTT\n\n" + srt.replace(/(\d\d:\d\d:\d\d),/g, "$1.") : srt); }
    if ((m = /^\/library\/parts\/\d+\/indexes\/sd\/(\d+)$/.exec(p))) return file(`${media}thumb-${String(Math.min(18, Math.floor(m[1] / 10000) + 1)).padStart(3, "0")}.jpg`, "image/jpeg");
    if (clip && /^\/library\/parts\/\d+\/\d+\//.test(p)) return file(`${CLIPS}/${clip.name}`, "video/x-matroska");
    if (/^\/library\/parts\//.test(p)) return file(media + (p.endsWith("mp4") ? "sample.mp4" : p.endsWith("-hdr.mkv") ? "sample-hdr.mkv" : "sample.mkv"), p.endsWith("mp4") ? "video/mp4" : "video/x-matroska");
    if (process.env.VERBOSE) console.log("404", req.method, req.url); send({}, 404);
  } catch (e) { console.error(req.method, req.url, e); if (!res.headersSent) send({ error: String(e) }, 500); }
}).listen(PORT, HOST, () => console.log(`Demo library on http://${HOST}:${PORT} (${all("movie").length} films, ${all("show").length} series)`));
