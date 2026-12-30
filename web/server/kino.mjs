// Only the Foyer server holds Kino OAuth credentials. Browsers get an opaque, same-site session.
import { randomBytes } from "node:crypto";

const base = "https://api.service-kp.com/";
const lifetime = 30 * 86400_000;
const activation = (uri) => {
  try {
    const url = new URL(uri);
    if (url.protocol === "https:" && ["kino.watch","kino.pub","www.kino.watch","www.kino.pub"].includes(url.hostname) && !url.username && !url.password) return url.href;
  } catch { /* old responses may not include a link */ }
  return "https://kino.watch/device";
};

class Failure extends Error {
  constructor(status, message) { super(message); this.status = status; }
}
const expired = () => new Failure(401, "Kino.watch sign-in expired. Sign in again.");
const invalid = () => new Failure(400, "Invalid Kino.watch request.");
const unavailable = () => new Failure(502, "Kino.watch couldn’t complete the request. Check your connection and subscription.");

function apiRoute(input) {
  const id = (value) => { if (!/^[1-9][0-9]{0,12}$/.test(String(value))) throw invalid(); return String(value); };
  const section = () => { if (!["movie", "serial"].includes(input.section)) throw invalid(); return input.section; };
  switch (input.action) {
    case "items": {
      const sorts = ["created-", "year-", "rating-", "title"];
      return ["items", { type: section(), page: id(input.page), perpage: "40", sort: sorts.includes(input.sort) ? input.sort : "created-" }];
    }
    case "fresh": case "hot": return ["items/" + input.action, { type: section() }];
    case "popular": return ["items/popular", {}];
    case "search": return ["items/search", { q: String(input.q ?? "").slice(0, 256) }];
    case "similar": return ["items/similar", { id: id(input.id) }];
    case "item": return ["items/" + id(input.id), { nolinks: input.links ? "0" : "1" }];
    case "links": return ["items/media-links", { mid: id(input.mid) }];
    case "movies": case "serials": return ["watching/" + input.action, {}];
    case "progress": return ["watching/marktime", { id: id(input.id), time: id(input.time), video: id(input.video), ...(input.season ? { season: id(input.season) } : {}) }];
    default: throw invalid();
  }
}

export function createKinoHandler({ env = process.env, request = fetch, now = Date.now } = {}) {
  const sessions = new Map();
  async function upstream(path, form) {
    const response = await request(base + path, { method: form ? "POST" : "GET", body: form, redirect: "error", signal: AbortSignal.timeout(25_000), headers: { Accept: "application/json" } });
    const data = await response.json().catch(() => ({}));
    return { status: response.status, data };
  }
  async function grant(type, fields = {}) {
    const client_id = env.FOYER_KINO_CLIENT_ID, client_secret = env.FOYER_KINO_CLIENT_SECRET;
    if (!client_id || !client_secret) throw new Failure(503, "Configure FOYER_KINO_CLIENT_ID and FOYER_KINO_CLIENT_SECRET on the Foyer server first.");
    const body = new URLSearchParams({ client_id, client_secret, grant_type: type, ...fields });
    const { data, status } = await upstream(type === "refresh_token" ? "oauth2/token" : "oauth2/device", body);
    if (type === "device_token" && ["authorization_pending", "slow_down"].includes(data.error)) return data;
    if (status >= 500) throw unavailable();
    if (data.error === "invalid_client") throw new Failure(503,"Check Foyer’s Kino.watch client registration.");
    if (status !== 200 || data.error) throw expired();
    return data;
  }
  function store(session, data) {
    if (!data.access_token || !(data.expires_in > 0) || !(data.refresh_token || session.refresh)) throw unavailable();
    session.access = data.access_token;
    session.refresh = data.refresh_token || session.refresh;
    session.tokenEnd = now() + data.expires_in * 1000;
    session.end = now() + lifetime;
  }
  async function refresh(session) {
    session.renewal ??= grant("refresh_token", { refresh_token: session.refresh })
      .then((data) => store(session, data)).finally(() => { session.renewal = undefined; });
    await session.renewal;
  }
  async function api(session, input) {
    const [route, params] = apiRoute(input);
    if (now() + 60_000 >= session.tokenEnd) await refresh(session);
    for (let attempt = 0; attempt < 2; attempt++) {
      const access_token = session.access;
      const { status, data } = await upstream("v1/" + route + "?" + new URLSearchParams({ ...params, access_token }));
      if (status === 401 || data.status === 401) {
        if (attempt) throw expired();
        if (session.access === access_token) await refresh(session);
        continue;
      }
      if (status !== 200 || data.status >= 400) throw unavailable();
      // Return just the payload of the requested operation.
      if (input.action === "progress") return { ok: true };
      if (input.action === "item") return { item: data.item };
      if (input.action === "links") return { files: data.files };
      return { items: data.items, pagination: data.pagination };
    }
  }
  return async function kinoHandler(req,res) {
    const reply = (status, data) => {
      res.writeHead(status, { "Content-Type": "application/json", "Cache-Control": "no-store" });
      res.end(JSON.stringify(data));
    };
    if (req.method !== "POST" || req.headers["content-type"]?.split(";")[0] !== "application/json" ||
        ![undefined,"same-origin"].includes(req.headers["sec-fetch-site"])) return reply(403, { error: "Not allowed." });
    const cookie = (id, age) => res.setHeader("Set-Cookie", "foyer_kino=" + id + "; Path=/api/kino; HttpOnly; SameSite=Strict; Max-Age=" + age + (req.socket.encrypted || req.headers.origin?.startsWith("https://") ? "; Secure" : ""));
    const sid = req.headers.cookie?.match(/(?:^|;\s*)foyer_kino=([0-9a-f]{64})(?:;|$)/)?.[1];
    for (const [key, session] of sessions) if (now() >= session.end) sessions.delete(key);
    try {
      let raw = "";
      for await (const chunk of req) { raw += chunk; if (raw.length > 4096) throw invalid(); }
      let input;
      try { input = JSON.parse(raw); } catch { throw invalid(); }
      if (!input?.action) throw invalid();
      if (input.action === "logout") { sessions.delete(sid); cookie("",0); return reply(200, {}); }
      if (input.action === "device") {
        if (sessions.size >= 1024) throw new Failure(429, "Too many sign-ins. Try again later.");
        const data = await grant("device_code");
        if (!data.code || !data.user_code || !(data.expires_in > 0)) throw unavailable();
        const key = randomBytes(32).toString("hex"), interval = Math.max(1,Number(data.interval) || 5);
        sessions.delete(sid);
        sessions.set(key, { code: data.code, end: now() + data.expires_in * 1000, next: now() + interval * 1000, interval });
        cookie(key, data.expires_in);
        return reply(200, { code: data.user_code, url: activation(data.verification_uri), interval });
      }
      const session = sessions.get(sid);
      if (!session) throw expired();
      if (input.action === "poll" && session.code) {
        if (session.next > now() || session.checking) return reply(200, { interval: session.interval });
        session.checking = true;
        let data;
        try { data = await grant("device_token", { code: session.code }); }
        finally { session.checking = false; }
        if (sessions.get(sid) !== session || now() >= session.end) throw expired();
        if (data.error) {
          if (data.error === "slow_down") session.interval += 5;
          session.next = now() + session.interval * 1000;
          return reply(200, { interval: session.interval });
        }
        store(session,data);
        delete session.code;
        const key = randomBytes(32).toString("hex");
        sessions.delete(sid); sessions.set(key,session); cookie(key, lifetime / 1000);
        void upstream("v1/device/notify?" + new URLSearchParams({ access_token: session.access }), new URLSearchParams({ title: "Foyer", hardware: "Web", software: "Browser" })).catch(() => {});
        return reply(200,{ ready: true });
      }
      if (!session.access) throw expired();
      if (input.action === "session") return reply(200,{ ready: true });
      return reply(200,await api(session,input));
    } catch (e) {
      if (e instanceof Failure) return reply(e.status,{ error: e.message });
      return reply(502,{ error: unavailable().message });
    }
  };
}
export const kinoHandler = createKinoHandler();
