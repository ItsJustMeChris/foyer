import { randomBytes } from "node:crypto";
import { Worker } from "node:worker_threads";
import { assets, media } from "./iptv/media.mjs";
import { Failure, invalid, unavailable } from "./iptv/network.mjs";

const lifetimeSeconds = 24 * 60 * 60;
const expired = () => new Failure(401, "Reconnect your Live TV source to continue.");
const busy = () => new Failure(429, "Live TV is busy. Please try again shortly.");

function start(config, onClose) {
  const worker = new Worker(new URL("./iptv/worker.mjs", import.meta.url), { resourceLimits: { maxOldGenerationSizeMb: 384 } });
  const calls = new Map(), lifetime = new AbortController();
  let serial = 0;
  function rpc(action, payload, signal) {
    if (lifetime.signal.aborted) throw expired();
    signal.throwIfAborted();
    if (calls.size >= 48) throw busy();
    const id = ++serial;
    return new Promise((resolve, reject) => {
      const cancel = () => {
        calls.delete(id);
        worker.postMessage({ action: "cancel", id });
        reject(new Failure(504, "The TV provider took too long to respond."));
      };
      signal.addEventListener("abort", cancel, { once: true });
      calls.set(id, ({ status, message, result }) => {
        signal.removeEventListener("abort", cancel);
        calls.delete(id);
        if (status) reject(new Failure(status, message)); else resolve(result);
      });
      worker.postMessage({ id, action, payload });
    });
  }
  function close() {
    if (lifetime.signal.aborted) return;
    lifetime.abort();
    for (const done of calls.values()) done(unavailable());
    onClose();
    void worker.terminate();
  }
  worker.on("message", (message) => calls.get(message.id)?.(message));
  worker.on("error", close);
  worker.on("exit", close);
  worker.unref();
  return { rpc, close, config, cache: assets(), signal: lifetime.signal, mediaCount: 0 };
}

async function body(req, max) {
  const data = [];
  let size = 0;
  for await (const chunk of req) {
    if ((size += chunk.length) > max) throw new Failure(413, "Live TV request too large.");
    data.push(chunk);
  }
  try {
    const value = JSON.parse(Buffer.concat(data).toString("utf8"));
    if (value && typeof value === "object" && !Array.isArray(value)) return value;
  } catch { /* no echo */ }
  throw invalid();
}

// Mount at /api/iptv. Sessions are process-local like Kino, with an independent
// opaque cookie. A failed or interrupted refresh leaves the old catalogue usable.
export function createIptvHandler() {
  const sessions = new Map();
  let imports = 0;
  return async function iptvHandler(req, res) {
    res.setHeader("Cache-Control", "no-store");
    res.setHeader("X-Content-Type-Options", "nosniff");
    res.setHeader("Referrer-Policy", "no-referrer");
    res.setHeader("Cross-Origin-Resource-Policy", "same-origin");
    res.setHeader("Content-Security-Policy", "default-src 'none'; sandbox");
    const send = (status, data) => {
      if (res.destroyed) return;
      if (res.headersSent) return res.destroy();
      res.writeHead(status, { "Content-Type": "application/json" });
      res.end(JSON.stringify(data));
    };
    const ok = (data) => send(200, data);
    const origin = req.headers.origin;
    const cookie = (id, age) => res.setHeader("Set-Cookie", "foyer_tv=" + id + "; Path=/api/iptv; HttpOnly; SameSite=Strict; Max-Age=" + age +
      (req.socket.encrypted || origin?.startsWith("https://") ? "; Secure" : ""));
    const disconnect = new AbortController();
    res.on("close", () => disconnect.abort());
    try {
      const method = req.method;
      const path = req.url.split("?")[0].replace(/^\/(?:api\/iptv\/)?/, "");
      const safeOrigin = !origin || origin === "https://" + req.headers.host || origin === "http://" + req.headers.host;
      const contentType = req.headers["content-type"]?.split(";")[0];
      if (!safeOrigin || ![undefined, "same-origin"].includes(req.headers["sec-fetch-site"]) ||
          (method === "POST" && contentType !== "application/json" && !(path === "refresh" && req.headers["content-length"] === "0")))
        return send(403, { error: "Only same-origin Live TV requests are allowed." });
      const sid = req.headers.cookie?.match(/(?:^|;\s*)foyer_tv=([0-9a-f]{64})(?:;|$)/)?.[1];
      const session = sessions.get(sid);
      if (method === "GET" && path === "session") return ok({ source: session?.source ?? null });
      if (method === "DELETE" && path === "session") {
        session?.close();
        cookie("", 0);
        return ok({ source: null });
      }

      if (method === "POST" && (path === "session" || path === "refresh")) {
        if (path === "refresh" && !session) throw expired();
        if (path === "refresh" && req.headers["content-length"] !== "0") await body(req, 4096);
        const config = path === "refresh" ? session.config : await body(req, 32 << 10);
        if (imports >= 2 || (!session && sessions.size + imports >= 8)) throw busy();
        const id = randomBytes(32).toString("hex");
        let timer;
        const next = start(config, () => { sessions.delete(id); clearTimeout(timer); });
        imports++;
        try {
          const signal = AbortSignal.any([disconnect.signal, AbortSignal.timeout(120_000)]);
          next.source = await next.rpc("import", config, signal);
          signal.throwIfAborted();
          if (session && sessions.get(sid) !== session) throw expired();
          sessions.set(id, next);
          timer = setTimeout(next.close, lifetimeSeconds * 1000).unref();
          session?.close();
          cookie(id, lifetimeSeconds);
          return ok({ source: next.source });
        } catch (error) { next.close(); throw error; }
        finally { imports--; }
      }

      if (!session) throw expired();
      const signal = AbortSignal.any([disconnect.signal, session.signal]);
      if (method === "POST" && (path === "stations" || path === "guide")) {
        const request = await body(req, path === "stations" ? 1 << 20 : 4096);
        const result = await session.rpc(path, request, AbortSignal.any([signal, AbortSignal.timeout(35_000)]));
        if (path === "stations") {
          for (const station of result.items) if (station.logo) station.logo = session.cache.add(station.logo, "image");
        } else {
          for (const list of Object.values(result.programmes)) {
            for (const show of list) if (show.image) show.image = session.cache.add(show.image, "image");
          }
        }
        return ok(result);
      }
      if (method === "GET" || method === "HEAD") return await media(req, res, path, session, signal);
      throw invalid();
    } catch (error) {
      const safe = error instanceof Failure ? error : unavailable();
      send(safe.status, { error: safe.message });
    }
  };
}

export const iptvHandler = createIptvHandler();
