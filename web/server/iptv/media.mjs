import { randomBytes } from "node:crypto";
import { pipeline } from "node:stream/promises";
import { address, chunks, Failure, invalid, open, text, unavailable } from "./network.mjs";

// The browser can only request URLs supplied by a station, guide or manifest. Tokens
// are scoped to the cookie session. Keep long-lived variant URLs apart from segments.
export function assets() {
  const images = new Map(), playlists = new Map(), segments = new Map();
  const salt = randomBytes(12).toString("hex");
  let next = 0;
  const reverse = new Map();
  function add(href, type) {
    const map = type === "image" ? images : type === "playlist" ? playlists : segments;
    const key = type + ":" + href;
    const id = reverse.get(key) ?? salt + (++next).toString(16);
    if (map.has(id)) map.delete(id);
    if (map.size >= (type === "playlist" ? 256 : 4096)) {
      const first = map.keys().next().value;
      reverse.delete(map.get(first).key);
      map.delete(first);
    }
    map.set(id, { href, type, key });
    reverse.set(key, id);
    // Keep a media extension where possible for players relying on URL type hints.
    const ext = type === "playlist" ? ".m3u8" : new URL(href).pathname.match(/\.(?:ts|m4s|mp4|m4a|aac|mp3|vtt|webm)$/i)?.[0];
    return "/api/iptv/asset/" + id + (ext ?? "");
  }
  function get(id) {
    const asset = images.get(id) ?? playlists.get(id) ?? segments.get(id);
    if (!asset) throw new Failure(404, "Stream expired. Reopen the station.");
    return asset;
  }
  return { add, get };
}

function manifest(raw, base, cache) {
  if (!raw.trimStart().startsWith("#EXTM3U")) throw unavailable();
  const rewrite = (value, playlist) => {
    const url = address(value, base);
    return cache.add(url.href, playlist || /\.m3u8?$/i.test(url.pathname) ? "playlist" : "media");
  };
  let variant = false, count = 0;
  return raw.split(/\r?\n/).map((line) => {
    const s = line.trim();
    if (!s || (s.startsWith("#") && !s.startsWith("#EXT"))) return "";
    if (s.startsWith("#EXT-X-STREAM-INF:")) variant = true;
    if (s.startsWith("#EXT")) {
      // Playlist, audio/subtitle renditions, keys, init maps and low-latency parts.
      const playlist = /^#EXT-X-(MEDIA|I-FRAME-STREAM-INF|RENDITION-REPORT|IMAGE-STREAM-INF):/.test(s);
      return s.replace(/\bURI="([^"]*)"/g, (_full, url) => 'URI="' + rewrite(url, playlist) + '"');
    }
    if (++count > 4000) throw new Failure(413, "This playlist is too long for live playback.");
    const path = rewrite(s, variant);
    variant = false;
    return path;
  }).join("\n");
}

export async function media(req, res, path, session, signal) {
  const { cache } = session;
  let target;
  const stream = /^stream\/([\da-f]{1,20})\/(index\.m3u8|stream\.ts)$/.exec(path);
  if (stream) {
    const { url, format } = await session.rpc("stream", { id: stream[1], ts: stream[2] === "stream.ts" }, signal);
    target = { href: url, type: format === "hls" ? "playlist" : format };
  } else if (/^asset\/[\da-f]+(?:\.[a-z\d]{2,4})?$/i.test(path)) target = cache.get(path.slice(6).split(".")[0]);
  else throw invalid();

  if (session.mediaCount >= 32) throw new Failure(429, "Too many requests. Try again shortly.");
  session.mediaCount++;
  try {
    const { href, type } = target;
    const range = req.headers.range;
    if (range && !/^bytes=(?:\d{1,16}-\d{0,16}|-\d{1,16})$/.test(range)) throw invalid();
    const feed = await open(address(href), signal, type === "playlist" ? undefined : range);
    const { response, url } = feed, h = response.headers;
    const mime = (h["content-type"] || "").split(";")[0].trim().toLowerCase();
    if (req.method === "HEAD") response.destroy();
    if (type === "image") {
      if (!/^image\/(?:png|gif|webp|jpeg|avif|bmp|x-icon)$/.test(mime)) { response.destroy(); throw unavailable(); }
      res.writeHead(200, { "Content-Type": mime, "Cache-Control": "private, max-age=3600" });
      return req.method === "HEAD" ? res.end() : await pipeline(chunks(feed, 6 << 20), res, { signal });
    }
    if (type === "playlist" || /mpegurl/.test(mime) || /\.m3u8$/i.test(url.pathname)) {
      const body = req.method === "HEAD" ? undefined : manifest(await text(feed, 2 << 20), url, cache);
      res.writeHead(200, { "Content-Type": "application/vnd.apple.mpegurl" });
      return res.end(body);
    }
    const headers = { "Content-Type": type === "ts" ? "video/mp2t" :
      (/^(?:video|audio)\/[-\w+.]+$/.test(mime) || mime === "text/vtt" ? mime : "application/octet-stream") };
    if (h["content-range"] && /^bytes \d+-\d+\/(?:\d+|\*)$/.test(h["content-range"])) headers["Content-Range"] = h["content-range"];
    if (h["accept-ranges"] === "bytes") headers["Accept-Ranges"] = "bytes";
    if (h["content-length"]) headers["Content-Length"] = h["content-length"];
    res.writeHead(response.statusCode, headers);
    // Continuous TS streams must not be buffered. Propagate disconnects upstream.
    return req.method === "HEAD" ? res.end() : await pipeline(response, res, { signal });
  } finally { session.mediaCount--; }
}
