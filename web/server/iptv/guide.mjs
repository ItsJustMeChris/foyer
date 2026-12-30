import { address, chunks, Failure } from "./network.mjs";

export function artwork(value, base) {
  if (typeof value !== "string" || !value.trim()) return;
  try { return address(value, base).href; } catch { return; }
}

const xmlText = (s) => s?.trim().replace(/^<!\[CDATA\[([\s\S]*?)\]\]>$/, "$1").replace(/&(amp|lt|gt|quot|apos|#\d{1,7}|#x[\da-fA-F]{1,6});/g, (_, name) => {
  if (name.startsWith("#")) {
    const n = name[1] === "x" ? parseInt(name.slice(2), 16) : Number(name.slice(1));
    return n <= 0x10ffff ? String.fromCodePoint(n) : "";
  }
  return { amp: "&", lt: "<", gt: ">", quot: '"', apos: "'" }[name];
});
export const attr = (s, key) => xmlText(new RegExp('(?:^|\\s)' + key + '\\s*=\\s*(["\\x27])(.*?)\\1', "i").exec(s)?.[2]);

function date(s) {
  const m = /^(\d{4})(\d\d)(\d\d)(\d\d)(\d\d)(\d\d)?(?:\s*([+-])(\d\d)(\d\d))?/.exec(s);
  if (!m) return NaN;
  const offset = m[7] ? (m[7] === "-" ? -1 : 1) * (Number(m[8]) * 60 + Number(m[9])) : 0;
  return Date.UTC(Number(m[1]), Number(m[2]) - 1, Number(m[3]), Number(m[4]), Number(m[5]) - offset, Number(m[6] ?? 0)) / 1000;
}

// Stream common XMLTV feeds without building a DOM. Never resolve entities/DTDs. Skip
// the channel metadata section and retain only a rolling window for IDs in this playlist.
export async function xmlGuide(feed, channels, now) {
  const byChannel = new Map(), decoder = new TextDecoder();
  let buffer = "", count = 0, header = false, hasFeed = false;
  for await (const bytes of chunks(feed, 512 << 20)) {
    buffer += decoder.decode(bytes, { stream: true });
    if (!header && /<tv[\s>]/.test(buffer)) header = true;
    let pos = 0;
    for (;;) {
      const p = buffer.indexOf("<programme", pos);
      if (p < 0) { buffer = buffer.slice(Math.max(pos, buffer.length - 10)); break; }
      const endTag = buffer.indexOf("</programme>", p);
      if (endTag < 0) {
        buffer = buffer.slice(p);
        if (buffer.length > 1 << 20) throw new Failure(413, "An XMLTV entry was too large.");
        break;
      }
      hasFeed = true;
      pos = endTag + 12;
      const record = buffer.slice(p, endTag), tag = record.slice(0, record.indexOf(">"));
      const id = attr(tag, "channel");
      if (!channels.has(id)) continue;
      const start = date(attr(tag, "start")), end = date(attr(tag, "stop"));
      if (!(end > now && start < now + 12 * 3600 && end > start)) continue;
      const title = xmlText(/<title\b[^>]*>([\s\S]*?)<\/title>/.exec(record)?.[1])?.slice(0, 256);
      if (!title) continue;
      const rows = byChannel.get(id) ?? [];
      if (rows.length >= 12 || count >= 240_000) continue;
      const icon = /<icon\s[^>]*>/.exec(record)?.[0];
      rows.push({ title, start, end, image: icon && artwork(attr(icon, "src"), feed.url),
        description: xmlText(/<desc\b[^>]*>([\s\S]*?)<\/desc>/.exec(record)?.[1])?.slice(0, 512) });
      byChannel.set(id, rows);
      count++;
    }
  }
  if (!header || !hasFeed) throw new Failure(422, "No programmes in the XMLTV guide. Check its address or leave it blank.");
  for (const rows of byChannel.values()) rows.sort((a, b) => a.start - b.start);
  return byChannel;
}

function decode(s) {
  if (typeof s !== "string" || !s) return;
  s = s.trim();
  if (/^[\da-z+/]+={0,2}$/i.test(s) && s.length % 4 === 0) {
    const decoded = Buffer.from(s, "base64").toString("utf8");
    if (!/[\u0000-\u0008\u000b\u000c\u000e-\u001f\ufffd]/.test(decoded)) return decoded;
  }
  return s;
}

export function shortGuide(data, base, now) {
  const rows = [];
  for (const entry of data?.epg_listings ?? []) {
    const title = decode(entry?.title)?.slice(0, 256), start = Number(entry?.start_timestamp), end = Number(entry?.stop_timestamp ?? entry?.end_timestamp);
    if (title && start > 0 && end < 10_000_000_000 && end > now && end > start) {
      rows.push({ title, start, end, description: decode(entry.description)?.slice(0, 1024),
        image: artwork(entry.image || entry.cover || entry.icon, base) });
    }
  }
  return rows.sort((a, b) => a.start - b.start).slice(0, 12);
}

// One queue per source, across all visible rows, tabs and outstanding page changes.
// A scroll abort drops queued/running work when the last viewer unsubscribes.
export function shortGuideCache(load) {
  const cache = new Map(), pending = new Map(), queue = [];
  let active = 0;
  function pump() {
    while (active < 4 && queue.length > 0) {
      const item = queue.shift();
      if (item.abort.signal.aborted) { item.done([]); continue; }
      active++;
      load(item.id, item.abort.signal).catch(() => []).then((rows) => {
        if (!item.abort.signal.aborted) {
          if (cache.size >= 512) cache.delete(cache.keys().next().value);
          cache.set(item.id, { rows, until: Date.now() + (rows.length ? 300_000 : 60_000) });
        }
        if (pending.get(item.id) === item) pending.delete(item.id);
        item.done(rows);
        active--;
        pump();
      });
    }
  }
  return async (id, signal) => {
    signal.throwIfAborted();
    const entry = cache.get(id);
    if (entry?.until > Date.now()) return entry.rows;
    cache.delete(id);
    if (!pending.has(id)) {
      if (pending.size >= 96) return [];
      const { promise, resolve } = Promise.withResolvers();
      const item = { id, promise, done: resolve, abort: new AbortController(), watchers: 0 };
      pending.set(id, item);
      queue.push(item);
      pump();
    }
    const item = pending.get(id);
    item.watchers++;
    const cancel = () => {
      if (--item.watchers === 0 && pending.get(id) === item) {
        pending.delete(id);
        item.abort.abort();
      }
    };
    signal.addEventListener("abort", cancel, { once: true });
    try { return await item.promise; } finally { signal.removeEventListener("abort", cancel); }
  };
}
