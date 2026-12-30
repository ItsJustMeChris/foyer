// Local synthetic Xtream Codes, M3U and XMLTV provider. The login is demo / demo.
// npm run iptv starts 30,000 stations. Override PORT and STATIONS for isolated tests.
import { createServer } from "node:http";
import { createReadStream, existsSync, readFileSync } from "node:fs";
import { Readable, pipeline } from "node:stream";
import { setTimeout as sleep } from "node:timers/promises";
import { createGzip } from "node:zlib";
import { variedGroup, variedStation } from "./varied-lineup.mjs";
import { backdrop, logo } from "./art.mjs";

// Opt in to a large gzipped response and a slow guide. Padding includes quoted
// delimiters, escaped quotes, nested objects and Unicode across chunk boundaries.
const heavy = process.env.HEAVY === "1";
const extra = heavy ? { tags: ['HD "east", west', '日本', '][,{}'], notes: "Programme metadata. ".repeat(130) } : undefined;
const varied = process.env.VARIED === "1";
const count = Number(process.env.STATIONS ?? (varied ? 52_000 : 30_000));
if (!Number.isInteger(count) || count < 1 || count > 1_000_000) throw Error("STATIONS must be between 1 and 1,000,000");
let concurrent = 0;
const stats = { catalogueBytes: 0, maxGuideConcurrency: 0, auth: 0, categories: 0, streams: 0, epg: 0, playlists: 0, xmltv: 0, logos: 0, images: 0, playback: 0, segments: 0 };
const featured = [
  ["Atlas", "Wild North", "Deep Blue", "After Dark", "Big Cats"],
  ["Apex", "Night Race", "Pit Lane", "Rally Review", "Race Replay"],
  ["Reel", "Midnight Run", "Film Club", "City Lights", "Late Show"],
  ["World", "Evening News", "The Brief", "News at Ten", "World Report"],
  ["Pulse", "Live Sessions", "Backstage", "After Hours", "New Music"],
];
const regions = ["UK", "US", "México", "Brasil", "Türkiye", "España", "France", "Deutschland", "日本", "مصر"];
const genres = ["Nature", "Sport", "Film", "News", "Music", "Food & Travel", "Science", "Drama", "Family", "Classics"];
const categories = (varied ? Array.from({length:932}, (_,i) => variedGroup(i)) : regions.flatMap(region => genres.map(genre => region + " | " + genre)))
  .slice(0, count).map((category_name, i) => ({ category_id: String(i + 1), category_name, parent_id: 0 }));
const valid = id => Number.isInteger(id) && id >= 1 && id <= count;
const category = id => {
  if (!varied || categories.length < 2) return categories[(id-1) % categories.length];
  return id <= 293 ? categories[0] : categories[1 + (id-294) % (categories.length-1)];
};
function name(id) {
  if (varied) return variedStation(id, category(id).category_name);
  if (featured[id - 1]) return featured[id - 1][0];
  if (id === count) return "Last Horizon " + id;
  if (id % 113 === 0) return "City Classics"; // Duplicate labels, unique IDs
  return category(id).category_name + " " + id + (id % 7 === 0 ? " HD" : "");
}
const logoURL = id => id % 37 === 0 ? "" : base + "/logo/" + (varied ? Math.min(6, id) : id) + ".png";
const still = id => base + "/art/" + id + ".jpg";
const channel = id => "station" + id + ".demo";
const current = () => Math.floor(Date.now() / 3_600_000) * 3600;
const since = current();
const b64 = text => Buffer.from(text).toString("base64");
const xml = text => text.replaceAll("&", "&amp;").replaceAll("<", "&lt;").replaceAll(">", "&gt;");
const iso = sec => new Date(sec * 1000).toISOString().slice(0, 19).replace("T", " ");
const stamp = sec => iso(sec).replace(/[- :]/g, "") + " +0000";
function title(id, start) {
  const slot = (start - since) / 3600;
  if (varied) return [["Evening Edition", "Market Report", "Today in Focus"], ["Weather Desk", "Forecast", "Across the Coast"], ["Live Football", "Postgame", "Sports Centre"]][id === 5 ? 1 : id < 6 ? 0 : 2][slot % 3];
  return featured[id - 1]?.[1 + (slot % 4)] ?? genres[(id - 1) % genres.length] + " Hour " + (slot + 1);
}
function epg(id, limit) {
  const now = current();
  // A few stations have no listings. Vary numeric and string timestamps as real providers do.
  const length = (varied ? id % 2 === 0 : id % 89 === 0) ? 0 : Math.min(24, Math.max(1, Number(limit) || 4));
  return { epg_listings: Array.from({ length }, (_, index) => {
    const start = now + index * 3600, end = start + 3600, programme = title(id, start);
    return { id: String(id * 100 + index), epg_id: String(id), channel_id: channel(id), lang: "en",
      title: b64(programme), description: b64(programme + " on " + name(id)), start: iso(start), end: iso(end),
      start_timestamp: String(start), stop_timestamp: id % 7 ? String(end) : end,
      image: !varied && index === 0 && id <= featured.length ? still(id) : "", now_playing: index === 0 ? 1 : 0, has_archive: 0 };
  }) };
}

// Yield small batches so a full XML guide export never allocates the whole feed in memory.
function* batches(rows) {
  let buf = "";
  for (const row of rows) {
    buf += row;
    if (buf.length >= 32768) { yield buf; buf = ""; }
  }
  if (buf) yield buf;
}
function* streams(filter) {
  let separator = "";
  yield "[";
  for (let id = 1; id <= count; id++) {
    const { category_id } = category(id);
    if (filter && filter !== category_id) continue;
    yield separator + JSON.stringify({
      num: 100 + id, name: name(id), stream_type: "live", stream_id: id % 17 ? id : String(id),
      stream_icon: logoURL(id), epg_channel_id: channel(id), added: String(since - id * 60), is_adult: "0",
      category_id: id % 19 ? category_id : Number(category_id), category_ids: [Number(category_id)],
      extra, custom_sid: null, tv_archive: 0, tv_archive_duration: 0, direct_source: "",
    });
    separator = ",";
  }
  yield "]";
}
function* playlist() {
  yield "#EXTM3U\n";
  for (let id = 1; id <= count; id++) {
    yield `#EXTINF:-1 tvg-id="${channel(id)}" tvg-chno="${id + 100}" tvg-logo="${logoURL(id)}" group-title="${category(id).category_name}",${name(id)}\n${base}/live/demo/demo/${id}.m3u8\n`;
  }
}
function* guide() {
  const now = current();
  yield '<?xml version="1.0" encoding="UTF-8"?>\n<tv>\n';
  for (let id = 1; id <= count; id++) yield `<channel id="${channel(id)}"><display-name>${xml(name(id))}</display-name></channel>\n`;
  for (let i = 0; i < 3; i++) {
    const start = now + i * 3600, span = `start="${stamp(start)}" stop="${stamp(start + 3600)}"`;
    for (let id = 1; id <= count; id++) {
      if (id % 89 === 0) continue;
      const icon = !i && id <= featured.length ? `<icon src="${still(id)}"/>` : "";
      yield `<programme ${span} channel="${channel(id)}"><title>${xml(title(id, start))}</title>${icon}</programme>\n`;
    }
  }
  yield "</tv>\n";
}

// Turn the prepared demo clip into a sliding, never-ending HLS window. Signal a
// discontinuity at each loop because the timestamps in the TS files restart.
const hls = new URL(".cache/media/hls/", import.meta.url);
const index = new URL("index.m3u8", hls);
if (!existsSync(index)) console.warn("Run npm run prepare-media before starting the server for playback. Catalogue and guides still work.");
const segments = [], manifest = existsSync(index) ? readFileSync(index, "utf8") : "";
let period = 0;
for (const [, duration, file] of manifest.matchAll(/#EXTINF:([\d.]+),.*\r?\n(\d+\.ts)/g)) {
  segments.push({ at: period, duration, file });
  period += Number(duration);
}
function live() {
  const t = Date.now() / 1000, n = segments.length, loop = Math.floor(t / period);
  const end = loop * n + segments.findLastIndex(seg => seg.at <= t % period), first = end - 10;
  let out = "#EXTM3U\n#EXT-X-VERSION:3\n" + manifest.match(/#EXT-X-TARGETDURATION:\d+/)[0] + "\n";
  out += `#EXT-X-MEDIA-SEQUENCE:${first}\n#EXT-X-DISCONTINUITY-SEQUENCE:${Math.floor(first / n)}\n`;
  for (let seq = first; seq < end; seq++) {
    const { duration, file } = segments[seq % n];
    if (seq !== first && seq % n === 0) out += "#EXT-X-DISCONTINUITY\n";
    out += `#EXTINF:${duration},\nsegments/${file}?seq=${seq}\n`;
  }
  return out;
}

const server = createServer(async (req, res) => {
  res.setHeader("Access-Control-Allow-Origin", "*");
  res.setHeader("Cache-Control", "no-store");
  const send = (type, data, status = 200) => {
    res.writeHead(status, { "Content-Type": type });
    if (req.method === "HEAD") { data.destroy?.(); return res.end(); }
    if (typeof data === "string" || Buffer.isBuffer(data)) return res.end(data);
    pipeline(data, res, () => {}); // Disconnects cancel large exports.
  };
  const json = data => send("application/json", JSON.stringify(data));
  try {
    const { pathname: path, searchParams: q } = new URL(req.url, base);
    if (path === "/stats") return json(stats);
    const auth = q.get("username") === "demo" && q.get("password") === "demo";
    if (path === "/player_api.php") {
      if (!auth) return json({ user_info: { auth: 0 } });
      const action = q.get("action");
      if (!action) {
        stats.auth++;
        return json({ user_info: { auth: 1, username: "demo", password: "demo", status: "Active", exp_date: null,
          max_connections: "1", active_cons: "0", allowed_output_formats: ["m3u8"] },
        server_info: { url: "127.0.0.1", port: String(server.address().port), server_protocol: "http", timezone: "UTC", timestamp_now: Math.floor(Date.now() / 1000) } });
      }
      if (action === "get_live_categories") { stats.categories++; return json(categories); }
      if (action === "get_live_streams") {
        stats.streams++;
        const records = streams(q.get("category_id"));
        function* counted() {
          for (const chunk of batches(records)) {
            stats.catalogueBytes += Buffer.byteLength(chunk);
            yield chunk;
          }
        }
        if (!heavy) return send("application/json", Readable.from(counted()));
        res.writeHead(200, { "Content-Type": "application/json", "Content-Encoding": "gzip" });
        return pipeline(Readable.from(counted()), createGzip({level: 1}), res, () => {});
      }
      if (action === "get_short_epg" && valid(Number(q.get("stream_id")))) {
        stats.epg++;
        if (heavy) {
          stats.maxGuideConcurrency = Math.max(stats.maxGuideConcurrency, ++concurrent);
          await sleep(180);
          concurrent--;
        }
        return json(epg(Number(q.get("stream_id")), q.get("limit")));
      }
      return json([]);
    }
    if (path === "/get.php" || path === "/xmltv.php") {
      if (!auth) return send("text/plain", "Login required", 401);
      if (path === "/get.php") { stats.playlists++; return send("application/x-mpegURL", Readable.from(batches(playlist()))); }
      stats.xmltv++; return send("application/xml", Readable.from(batches(guide())));
    }
    const image = path.match(/^\/(logo|art)\/(\d+)\.(?:png|jpg)$/);
    if (image && valid(Number(image[2]))) {
      const id = Number(image[2]);
      res.setHeader("Cache-Control", "public, max-age=3600");
      if (image[1] === "logo") { stats.logos++; return send("image/png", await logo(varied ? "METRO" : name(id), 256, 96)); }
      stats.images++;
      const file = new URL(`art/${id}.jpg`, import.meta.url);
      return send("image/jpeg", existsSync(file) ? createReadStream(file) : await backdrop(name(id), 800, 450));
    }
    const playback = path.match(/^\/live\/demo\/demo\/(\d+)\.m3u8$/);
    if (playback && valid(Number(playback[1]))) {
      stats.playback++;
      if (!segments.length) return send("text/plain", "Run npm run prepare-media and restart", 503);
      return send("application/vnd.apple.mpegurl", live());
    }
    const ts = path.match(/^\/live\/demo\/demo\/segments\/(\d+\.ts)$/);
    if (ts && segments.some(seg => seg.file === ts[1])) {
      stats.segments++; return send("video/mp2t", createReadStream(new URL(ts[1], hls)));
    }
    return send("text/plain", "Not found", 404);
  } catch {
    if (res.headersSent) res.destroy(); else send("text/plain", "Demo request failed", 500);
  }
});
let base;
server.listen(Number(process.env.PORT ?? 32500), "127.0.0.1", () => {
  base = "http://127.0.0.1:" + server.address().port;
  console.log(`Foyer IPTV demo: ${base} — ${count} stations — demo / demo`);
});
