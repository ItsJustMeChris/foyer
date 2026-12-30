import { createHash } from "node:crypto";
import { setMaxListeners } from "node:events";
import { attr, artwork, shortGuide, shortGuideCache, xmlGuide } from "./guide.mjs";
import { address, chunks, Failure, invalid, open, text, unavailable } from "./network.mjs";
import { display, fold, searchable } from "./labels.mjs";

const key = (...fields) => createHash("sha256").update(JSON.stringify(fields)).digest("hex").slice(0, 20);
const clean = (s, length = 256) => typeof s === "string" || typeof s === "number" ? String(s).trim().slice(0, length) : "";
const seconds = () => Math.floor(Date.now() / 1000);
const json = async (url, signal, limit) => {
  const raw = await text(await open(url, signal), limit);
  try { return JSON.parse(raw); } catch { throw unavailable(); }
};

// Xtream's live-streams endpoint returns a single, unpaged JSON array. Split only
// at top-level separators, leaving string escapes and nested metadata to JSON.parse.
// This keeps the response bytes, JSON text and 30k raw objects out of memory together.
async function streamRows(feed, visit) {
  const decoder = new TextDecoder();
  let pending = "", depth = 0, quote = false, escape = false, opened = false, ended = false;
  for await (const part of chunks(feed, 96 << 20)) {
    const input = decoder.decode(part, { stream: true });
    let start = 0;
    for (let i = 0; i < input.length; i++) {
      const c = input[i];
      if (!opened || ended) {
        if (c === "[" && !opened) opened = true;
        else if (!/\s/.test(c)) throw unavailable();
        start = i + 1;
      } else if (quote) {
        if (escape) escape = false;
        else if (c === "\\") escape = true;
        else if (c === '"') quote = false;
      } else if (c === '"') quote = true;
      else if (c === "{" || c === "[") depth++;
      else if (!depth && (c === "," || c === "]")) {
        const value = (pending + input.slice(start, i)).trim();
        if (value) visit(JSON.parse(value));
        pending = "";
        start = i + 1;
        ended = c === "]";
      } else if (c === "}" || c === "]") depth--;
    }
    pending += input.slice(start);
    if (pending.length > 1 << 20) throw new Failure(413, "A station record was too large.");
  }
  if (!ended) throw unavailable();
}

async function xtream(config, base, signal, add) {
  const { username, password } = config;
  if (![username, password].every((s) => typeof s === "string" && s && s.length <= 1024 && s !== ".." && s !== ".")) throw invalid();
  base.pathname = base.pathname.replace(/\/(?:player_api\.php|get\.php)?$/i, "") + "/";
  base.search = "";
  const api = (action, params = {}) => {
    const url = new URL("player_api.php", base);
    url.search = new URLSearchParams({ username, password, ...(action && { action }), ...params });
    return url;
  };
  const auth = await json(api(), signal, 1 << 20);
  if (Number(auth?.user_info?.auth) !== 1 || /^(expired|disabled|banned)$/i.test(auth.user_info.status))
    throw new Failure(403, "Check your Xtream Codes username, password and subscription.");
  const formats = auth.user_info.allowed_output_formats;
  const format = Array.isArray(formats) && formats.includes("ts") && !formats.includes("m3u8") ? "ts" : "hls";
  const groups = new Map();
  const categories = await json(api("get_live_categories"), signal, 8 << 20).catch(() => []);
  if (Array.isArray(categories)) {
    for (const row of categories) groups.set(clean(row?.category_id, 64), clean(row?.category_name, 160));
  }
  await streamRows(await open(api("get_live_streams"), signal), (row) => {
    const id = clean(row?.stream_id, 64);
    if (!/^\d{1,20}$/.test(id) || !clean(row.name)) return;
    const groupId = clean(row.category_id ?? row.category_ids?.[0], 64);
    add({ id, name: clean(row.name), number: clean(row.num, 20), groupId,
      group: groups.get(groupId) || clean(row.category_name, 160) || (groupId && "Group " + groupId),
      logo: artwork(row.stream_icon, base), format });
  });
  // Keep one credential prefix, not 30k copies of a secret URL.
  const prefix = new URL("live/" + encodeURIComponent(username) + "/" + encodeURIComponent(password) + "/", base);
  return {
    id: key("xtream", base.href, username), guide: true,
    stream: (row, ts) => new URL(row.id + (ts ? ".ts" : ".m3u8"), prefix).href,
    programmes: shortGuideCache(async (id, cancel) => {
      const url = api("get_short_epg", { stream_id: id, limit: "12" });
      const data = await json(url, AbortSignal.any([cancel, AbortSignal.timeout(5_000)]), 2 << 20);
      return shortGuide(data, base, seconds());
    }),
  };
}

// Parse lines incrementally. Relative URLs resolve against the final playlist location.
async function m3u(config, base, signal, add) {
  const playlist = await open(base, signal);
  const channels = new Map(), ids = new Map(), decoder = new TextDecoder();
  let current, buffer = "";
  for await (const part of chunks(playlist, 96 << 20)) {
    buffer += decoder.decode(part, { stream: true });
    const lines = buffer.split(/\r?\n/);
    buffer = lines.pop();
    if (buffer.length > 64 * 1024) throw new Failure(413, "A playlist line was too large.");
    for (const line of lines) parse(line.trim());
  }
  parse((buffer + decoder.decode()).trim());
  function parse(line) {
    if (!line) return;
    if (line.startsWith("#EXTINF:")) {
      let quote = false, i = 0;
      for (; i < line.length; i++) {
        if (line[i] === '"') quote = !quote;
        if (line[i] === "," && !quote) break;
      }
      current = { name: clean(line.slice(i + 1)) || clean(attr(line, "tvg-name")),
        group: clean(attr(line, "group-title"), 160), number: clean(attr(line, "tvg-chno"), 20),
        tvg: clean(attr(line, "tvg-id")), logo: artwork(attr(line, "tvg-logo"), playlist.url) };
    } else if (current && line.startsWith("#EXTGRP:")) {
      current.group = clean(line.slice(8), 160);
    } else if (current && !line.startsWith("#")) {
      const row = current;
      current = undefined;
      if (!row.name) return;
      const stream = artwork(line, playlist.url);
      if (!stream) return;
      const path = new URL(stream).pathname;
      const format = /\.(?:ts|mts|m2ts)$/i.test(path) ? "ts" : /\.(?:mp4|mov|webm|m4a|mp3|aac)$/i.test(path) ? "file" : "hls";
      let id = key(row.tvg || row.name, row.group, path.split("/").pop());
      // Distinct playlist rows can carry the exact same name and URL. Preserve
      // the established IDs for the first two and keep later copies selectable.
      if (ids.has(id)) {
        const alternate = key(id, stream);
        const index = ids.get(alternate) ?? 0;
        ids.set(alternate, index + 1);
        id = index === 0 ? alternate : key(alternate, index);
      } else ids.set(id, 1);
      if (row.tvg) channels.set(id, row.tvg);
      add({ ...row, id, stream, format, groupId: row.group && key(row.group) });
    }
  }

  let guide;
  if (config.guideUrl) guide = await xmlGuide(await open(address(config.guideUrl), signal), new Set(channels.values()), seconds());
  return {
    id: key("m3u", base.origin, base.pathname, base.searchParams.get("username")), guide: !!guide,
    stream: (row) => row.stream,
    programmes: async (id) => guide?.get(channels.get(id)) ?? [],
  };
}

// Count copies across the full lineup so ordinals stay stable across pages,
// favourites and filtered searches. Different broadcast markets stay distinct.
function numberVariants(rows) {
  const sets = new Map();
  for (const row of rows) {
    const id = JSON.stringify([row.groupId, row.region, row.label.toLowerCase(), row.location?.toLowerCase()]);
    if (!sets.has(id)) sets.set(id, []);
    sets.get(id).push(row);
  }
  for (const set of sets.values()) {
    if (set.length < 2) continue;
    set.forEach((row, i) => { row.variantIndex = i + 1; row.variantCount = set.length; });
  }
}

function checkIds(ids, limit) {
  if (!Array.isArray(ids) || ids.length > limit || ids.some((id) => typeof id !== "string" || id.length > 64)) throw invalid();
}

export async function catalogue(config, signal) {
  if (!config || !["xtream", "m3u"].includes(config.kind) || typeof config.url !== "string") throw invalid();
  const rows = [], stations = new Map(), groups = new Map();
  function add(row) {
    if (stations.has(row.id)) return;
    const fields = display(row.name, true);
    if (!fields) return;
    if (rows.length >= 150_000) throw new Failure(413, "Use a playlist with up to 150,000 live stations.");
    row.group ||= "Other";
    row.groupId ||= "_";
    row.number ||= String(rows.length + 1);
    const id = row.groupId;
    if (!groups.has(id)) {
      if (groups.size >= 5_000) throw new Failure(413, "Use a playlist with fewer groups.");
      const { label, region, quality } = display(row.group);
      groups.set(id, { id, name: row.group, count: 0, label, region, quality });
    }
    const parent = groups.get(id);
    parent.count++;
    row.label = fields.label;
    row.location = fields.location;
    row.region = parent.region || fields.region;
    row.quality = fields.quality || parent.quality;
    row.groupLabel = parent.label;
    row.search = searchable(row.name) + " " + fold(row.number);
    rows.push(row);
    stations.set(row.id, row);
  }
  const provider = await (config.kind === "m3u" ? m3u : xtream)(config, address(config.url), signal, add);
  if (!rows.length) throw new Failure(422, "No playable live stations found. Check this source.");
  numberVariants(rows);
  const source = { id: provider.id, kind: config.kind, name: clean(config.name, 80) || "Live TV",
    count: rows.length, groups: Array.from(groups.values()), guide: provider.guide };

  // One search entry per group keeps repeated provider text out of the station index.
  const groupSearch = new Map();
  for (const group of groups.values()) groupSearch.set(group.id, searchable(group.name) + " " + (group.region || "").toLowerCase());

  // Cache only the latest search index. Successive pages are slices, never a full transfer.
  let last, matches;
  function page({ q = "", group = "", region = "", ids, offset = 0, limit = 60 }) {
    if (!Number.isSafeInteger(offset) || offset < 0 || !Number.isInteger(limit) || limit < 1 || limit > 200 ||
        typeof q !== "string" || q.length > 256 || typeof group !== "string" || group.length > 64 ||
        typeof region !== "string" || region.length > 16) throw invalid();
    const query = fold(q), key = JSON.stringify([group, region, query]);
    let found;
    if (ids && !query && !group && !region && ids.length === 1) {
      checkIds(ids, 1);
      const station = stations.get(ids[0]);
      found = station ? [station] : [];
    } else {
      if (last !== key) {
        last = key;
        const words = query ? query.split(" ") : [];
        matches = !group && !region && !query ? rows : rows.filter((r) => {
          if ((group && group !== r.groupId) || (region && region !== r.region)) return false;
          const groupText = groupSearch.get(r.groupId);
          return words.every((word) => r.search.includes(word) || groupText.includes(word));
        });
      }
      found = matches;
      if (ids !== undefined) {
        checkIds(ids, 30_000);
        const selected = new Set(ids);
        found = matches.filter((s) => selected.has(s.id));
      }
    }
    return { total: found.length, items: found.slice(offset, offset + limit)
      .map(({ id, number, name, group, logo, format, label, region, quality, location, groupLabel, groupId, variantIndex, variantCount }) =>
        ({ id, number, name, group, logo, format, label, region, quality, location, groupLabel, groupId, variantIndex, variantCount })) };
  }

  async function schedule({ ids }, signal) {
    checkIds(ids, 24);
    setMaxListeners(30, signal);
    const programmes = {};
    await Promise.all([...new Set(ids)].map(async (id) => {
      if (!stations.has(id)) return;
      const list = await provider.programmes(id, signal);
      programmes[id] = list.filter((row) => row.end > seconds());
    }));
    return { programmes };
  }
  function stream({ id, ts }) {
    const row = stations.get(id);
    if (!row) throw new Failure(404, "That station is unavailable.");
    return { url: provider.stream(row, ts), format: ts ? "ts" : config.kind === "xtream" ? "hls" : row.format };
  }
  return { source, page, schedule, stream };
}
