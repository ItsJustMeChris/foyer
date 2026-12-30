// Only connect to a checked address. Never forward browser cookies, arbitrary headers or
// upstream error messages (many providers put the password in the request path).
import { request as http } from "node:http";
import { request as https } from "node:https";
import { createGunzip, createInflate, createBrotliDecompress } from "node:zlib";
import { resolve } from "../lists.mjs";

export class Failure extends Error {
  constructor(status, message) { super(message); this.status = status; }
}
export const invalid = () => new Failure(400, "Invalid Live TV request.");
export const unavailable = () => new Failure(502, "The TV source did not respond correctly. Check the server address and your subscription.");

export function address(raw, base) {
  try {
    const url = new URL(raw, base);
    if (["http:", "https:"].includes(url.protocol) && !url.username && !url.password && url.href.length <= 8192) {
      url.hash = "";
      return url;
    }
  } catch { /* omit the URL */ }
  throw new Failure(400, "Use an HTTP or HTTPS address without embedded sign-in details.");
}

export async function open(url, signal, range) {
  for (let hop = 0; hop <= 4; hop++) {
    signal.throwIfAborted();
    const target = await resolve(url.hostname).catch((error) => {
      if (error.status === 403) throw new Failure(403, error.message);
      throw unavailable();
    });
    signal.throwIfAborted();
    const response = await new Promise((done, fail) => {
      const req = (url.protocol === "https:" ? https : http)(url, {
        signal, headers: { "User-Agent": "Foyer/0.1", Accept: "*/*", "Accept-Encoding": "identity", ...(range && { Range: range }) },
        lookup: (_host, options, cb) => options.all ? cb(null, [target]) : cb(null, target.address, target.family),
      }, done);
      req.setTimeout(20_000, () => req.destroy(unavailable()));
      req.on("error", fail);
      req.end();
    });
    if (response.statusCode === 200 || response.statusCode === 206) return { response, url };
    response.destroy();
    if (response.statusCode >= 300 && response.statusCode < 400 && response.headers.location) {
      url = address(response.headers.location, url);
      continue;
    }
    if ([401, 403].includes(response.statusCode)) throw new Failure(403, "The provider declined access. Check your details and subscription.");
    if (response.statusCode === 416) throw new Failure(416, "The stream does not have this range.");
    throw unavailable();
  }
  throw new Failure(502, "Too many TV source redirects.");
}

// Enforce the limit after decompression, including .xml.gz feeds served without Content-Encoding.
export async function* chunks({ response, url }, max) {
  const encoding = response.headers["content-encoding"];
  const gzip = encoding === "gzip" || /\.gz$/i.test(url.pathname) || response.headers["content-type"]?.includes("application/gzip");
  const decoder = gzip ? createGunzip() : encoding === "deflate" ? createInflate() : encoding === "br" ? createBrotliDecompress() : null;
  const stream = decoder ? response.on("error", (error) => decoder.destroy(error)).pipe(decoder) : response;
  let size = 0;
  try {
    for await (const chunk of stream) {
      if ((size += chunk.length) > max) throw new Failure(413, "The TV source is too large. Use a smaller playlist or guide.");
      yield chunk;
    }
  } finally { response.destroy(); }
}

export async function text(feed, max) {
  const data = [];
  for await (const chunk of chunks(feed, max)) data.push(chunk);
  return Buffer.concat(data).toString("utf8").replace(/^\uFEFF/, "");
}
