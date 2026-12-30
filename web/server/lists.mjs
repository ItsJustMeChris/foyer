// Fetches public lists for the browser: list sites don't send CORS headers.
// This is a proxy, so it is deliberately narrow: same-origin callers only, no private
// addresses unless FOYER_ALLOW_LAN=1, no caller-supplied headers, and a size and time limit.
// Trakt, TMDB and Radarr do allow browsers, so their keys never pass through here.
import { lookup } from "node:dns/promises";
import { request as httpRequest } from "node:http";
import { request as httpsRequest } from "node:https";
import { BlockList, isIP } from "node:net";

const MAX_BYTES = 12 * 1024 * 1024, TIMEOUT = 25_000, MAX_REDIRECTS = 4;
const allowLan = () => process.env.FOYER_ALLOW_LAN === "1";

const blocked = new BlockList();
for (const [net, bits] of [["0.0.0.0", 8], ["10.0.0.0", 8], ["100.64.0.0", 10], ["127.0.0.0", 8], ["169.254.0.0", 16], ["172.16.0.0", 12], ["192.0.0.0", 24], ["192.168.0.0", 16], ["198.18.0.0", 15], ["224.0.0.0", 4], ["240.0.0.0", 4]]) blocked.addSubnet(net, bits, "ipv4");
for (const [net, bits] of [["::", 128], ["::1", 128], ["fc00::", 7], ["fe80::", 10], ["ff00::", 8], ["64:ff9b::", 96], ["2002::", 16]]) blocked.addSubnet(net, bits, "ipv6");

export function isPrivate(address) {
  const mapped = /^::ffff:(\d+\.\d+\.\d+\.\d+)$/i.exec(address)?.[1];
  if (mapped) return blocked.check(mapped, "ipv4");
  if (/^::ffff:/i.test(address)) return true;
  return blocked.check(address, isIP(address) === 6 ? "ipv6" : "ipv4");
}

class ListError extends Error { constructor(status, message) { super(message); this.status = status; } }

export async function resolve(hostname) {
  const host = hostname.replace(/^\[|\]$/g, "");
  const found = isIP(host) ? [{ address: host, family: isIP(host) }] : await lookup(host, { all: true }).catch(() => { throw new ListError(502, `${host} can't be found.`); });
  if (!allowLan() && found.some((a) => isPrivate(a.address))) throw new ListError(403, "That address is on a private network. Start the Foyer server with FOYER_ALLOW_LAN=1 to allow it.");
  return found[0];
}

function request(url, target, json) {
  return new Promise((done, fail) => {
    const req = (url.protocol === "https:" ? httpsRequest : httpRequest)(url, {
      method: json ? "POST" : "GET",
      headers: { Accept: "application/json, application/rss+xml, application/xml;q=0.9, */*;q=0.5", "User-Agent": "Foyer/0.1", ...(json && { "Content-Type": "application/json" }) },
      // Connect to the address that was checked, so DNS can't change between check and use.
      lookup: (_host, options, cb) => (options.all ? cb(null, [target]) : cb(null, target.address, target.family)),
      signal: AbortSignal.timeout(TIMEOUT),
    }, (res) => {
      const chunks = []; let size = 0;
      res.on("data", (chunk) => { size += chunk.length; if (size > MAX_BYTES) { req.destroy(); fail(new ListError(413, "That list is too large.")); } else chunks.push(chunk); });
      res.on("end", () => done({ status: res.statusCode, headers: res.headers, body: Buffer.concat(chunks) }));
      res.on("error", fail);
    });
    req.on("error", (e) => fail(e.name === "AbortError" || e.name === "TimeoutError" ? new ListError(504, `${url.hostname} took too long to answer.`) : new ListError(502, `Couldn't reach ${url.hostname}.`)));
    req.end(json);
  });
}

export async function fetchList(address) {
  let url;
  try { url = new URL(address); } catch { throw new ListError(400, "That isn't a web address."); }
  for (let hop = 0; hop <= MAX_REDIRECTS; hop++) {
    if (!["http:", "https:"].includes(url.protocol)) throw new ListError(400, "Only http and https addresses work.");
    const res = await request(url, await resolve(url.hostname));
    if (res.status >= 300 && res.status < 400 && res.headers.location) {
      url = new URL(res.headers.location, url);
      continue;
    }
    return res;
  }
  throw new ListError(508, "That address redirects too many times.");
}

// The only upstream POST. Never forward a caller's request body, headers or redirects.
export async function prepareIMDb(sourceUrl) {
  if (typeof sourceUrl !== "string" || !/^https:\/\/www\.imdb\.com\/(list\/ls[0-9]{1,16}|user\/(ur[0-9]{1,16}|p\.[a-zA-Z0-9_-]{1,64})\/watchlist)\/$/.test(sourceUrl))
    throw new ListError(400, "Expected an IMDb list or watchlist.");
  const url = new URL("https://watcharr.lunarwerx.com/api/create");
  return request(url, await resolve(url.hostname), JSON.stringify({ sourceUrl }));
}

/** Connect-style handler for POST /api/list. */
export async function listHandler(req, res) {
  const reply = (status, body) => { res.writeHead(status, { "Content-Type": "application/json", "Cache-Control": "no-store" }); res.end(JSON.stringify(body)); };
  if (req.method !== "POST") return reply(405, { error: "Use POST." });
  // JSON content type forces a preflight cross-site, and we never answer one.
  if (!req.headers["content-type"]?.startsWith("application/json") || !["same-origin", undefined].includes(req.headers["sec-fetch-site"])) return reply(403, { error: "Not allowed." });
  try {
    let raw = "";
    for await (const chunk of req) { raw += chunk; if (raw.length > 8192) throw new ListError(413, "Request too large."); }
    let body; try { body = JSON.parse(raw); } catch { throw new ListError(400, "Bad request."); }
    const list = body.imdb !== undefined ? await prepareIMDb(body.imdb) : await fetchList(body.url);
    reply(200, { status: list.status, body: list.body.toString("utf8") });
  } catch (error) { reply(error.status ?? 500, { error: error.status ? error.message : "Something went wrong fetching that list." }); if (!error.status) console.error(error); }
}
