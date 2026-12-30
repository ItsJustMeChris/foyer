import { afterEach, describe, expect, it, vi } from "vitest";
import { createServer } from "node:http";
import { gzipSync } from "node:zlib";
import { createIptvHandler } from "./iptv.mjs";

const servers = [];
async function listen(handler) {
  const server = createServer(handler);
  servers.push(server);
  await new Promise((done) => server.listen(0, "127.0.0.1", done));
  return "http://127.0.0.1:" + server.address().port;
}
afterEach(async () => {
  vi.unstubAllEnvs();
  for (const server of servers.splice(0)) {
    server.closeAllConnections();
    await new Promise((done) => server.close(done));
  }
});

function browser(origin) {
  let cookie = "";
  const send = async (path, data, method = data ? "POST" : "GET") => {
    const result = await fetch(origin + "/api/iptv/" + path, {
      method, headers: { origin, cookie, "Content-Type": "application/json" }, body: JSON.stringify(data),
    });
    const set = result.headers.get("set-cookie");
    if (set) {
      expect(set).toContain("HttpOnly; SameSite=Strict");
      cookie = set.split(";")[0];
    }
    const payload = await result.json();
    if (!result.ok) return { status: result.status, ...payload };
    return payload;
  };
  const read = (path, headers) => fetch(origin + path, { headers: { cookie, ...headers } });
  return { send, read };
}

describe("Live TV", () => {
  it("keeps sign-ins private and requires explicit opt-in for a local source", async () => {
    vi.stubEnv("FOYER_ALLOW_LAN", "");
    const base = await listen(createIptvHandler());
    const { send } = browser(base);
    const config = { kind: "xtream", url: base, username: "user", password: "private-test" };
    expect(await send("session")).toEqual({ source: null });
    expect(await send("session", config)).toMatchObject({ status: 403, error: expect.stringContaining("FOYER_ALLOW_LAN") });
    const result = await fetch(base + "/api/iptv/session", { method: "POST", headers: { origin: "https://other.example", "Content-Type": "application/json" }, body: JSON.stringify(config) });
    expect(result.status).toBe(403);
    expect(await send("session", { ...config, url: "file:///invalid" })).toMatchObject({ status: 400 });
  });

  it("pages 30,000 stations, deduplicates and limits guide lookups, and plays a scoped HLS variant", async () => {
    vi.stubEnv("FOYER_ALLOW_LAN", "1");
    const counters = { imports: 0, guide: 0, max: 0, active: 0 };
    const secret = "test-only+&?=";
    let available = true;
    const url = await listen((req, res) => {
      const { pathname, searchParams } = new URL(req.url, url);
      const send = (data) => res.end(JSON.stringify(data));
      if (pathname === "/player_api.php") {
        if (!available || searchParams.get("password") !== secret) return send({ user_info: { auth: 0 } });
        switch (searchParams.get("action")) {
          case "get_live_categories": return send([{ category_id: "1", category_name: "Films" }, { category_id: 2, category_name: "News" }]);
          case "get_live_streams":
            counters.imports++;
            return send(Array.from({ length: 30_000 }, (_, i) => ({
              stream_id: i % 2 ? String(i + 1) : i + 1, num: String(i + 101),
              name: i === 29_999 ? "Café Horizon" : "Channel " + (i + 1),
              category_id: i % 2 + 1, stream_icon: url + "/logo?password=private",
            })));
          case "get_short_epg": {
            counters.guide++;
            counters.max = Math.max(counters.max, ++counters.active);
            const start = Math.floor(Date.now() / 1000);
            return setTimeout(() => {
              counters.active--;
              send({ epg_listings: [{ title: Buffer.from("Interview").toString("base64"), start_timestamp: String(start),
                stop_timestamp: start + 3600, image: "art.png" }] });
            }, 15);
          }
          default: return send({ user_info: { auth: 1, status: "Active" } });
        }
      }
      if (pathname === "/live/name/" + encodeURIComponent(secret) + "/30000.m3u8")
        return res.writeHead(302, { Location: "/media/master.m3u8?private" }).end();
      if (pathname === "/media/master.m3u8") return res.end("#EXTM3U\n#EXT-X-STREAM-INF:BANDWIDTH=1000000\nvariant?private\n");
      if (pathname === "/media/variant") return res.end('#EXTM3U\n#EXT-X-MAP:URI="init?private"\n#EXTINF:6,\nchunk?private\n');
      if (pathname === "/media/chunk" && req.headers.range === "bytes=0-2")
        return res.writeHead(206, { "Content-Range": "bytes 0-2/20", "Content-Type": "video/mp2t" }).end("abc");
      if (pathname === "/logo") return res.writeHead(200, { "Content-Type": "image/png" }).end("png");
      res.writeHead(404).end();
    });
    const base = await listen(createIptvHandler());
    const { send, read } = browser(base);
    try {
      const { source } = await send("session", { kind: "xtream", name: "Test", url, username: "name", password: secret });
      expect(source).toMatchObject({ count: 30_000, groups: [{ id: "1", count: 15_000 }, { id: "2", count: 15_000 }] });
      expect(await browser(base).send("session")).toEqual({ source: null });
      const page = await send("stations", { offset: 29_990, limit: 64 });
      expect(page.items).toHaveLength(10);
      expect(page.total).toBe(30_000);
      const last = page.items.at(-1);
      expect(last).toMatchObject({ id: "30000", name: "Café Horizon", group: "News" });
      expect(JSON.stringify([source, page])).not.toMatch(/private|test-only|127\.0\.0\.1/);
      expect(await (await read(last.logo)).text()).toBe("png");
      expect(await send("stations", { group: "2", q: "cafe" })).toEqual({ total: 1, items: [last] });
      expect((await send("stations", { ids: ["1", "30000"] })).total).toBe(2);
      expect((await send("stations", { limit: 201 })).status).toBe(400);
      expect(counters).toMatchObject({ imports: 1, guide: 0 });
      const ids = page.items.map((s) => s.id);
      const guide = () => send("guide", { ids });
      const [a, b] = await Promise.all([guide(), guide()]);
      expect(a.programmes["30000"][0]).toMatchObject({ title: "Interview", image: expect.stringMatching(/^\/api\/iptv\/asset\//) });
      expect(a).toEqual(b);
      await guide();
      expect(counters.guide).toBe(10);
      expect(counters.max).toBeLessThanOrEqual(4);
      expect((await send("guide", { ids: Array(25).fill("1") })).status).toBe(400);
      const master = await (await read("/api/iptv/stream/30000/index.m3u8")).text();
      expect(master).toMatch(/^#EXTM3U/);
      const variant = await (await read(master.trim().split("\n").at(-1))).text();
      expect(master + variant).not.toContain("private");
      expect(variant).toContain('URI="/api/iptv/asset/');
      const path = variant.trim().split("\n").at(-1);
      expect((await browser(base).read(path)).status).toBe(401);
      const data = await read(path, { Range: "bytes=0-2" });
      expect(data.status).toBe(206);
      expect(await data.text()).toBe("abc");
      expect((await send("refresh", {})).source.id).toBe(source.id);
      available = false;
      expect((await send("refresh", {})).status).toBe(403);
      expect((await send("session")).source.id).toBe(source.id);
    } finally { await send("session", undefined, "DELETE"); }
    expect(await send("session")).toEqual({ source: null });
  }, 15_000);

  it("matches XMLTV guide IDs and timezones and resolves relative playlist media", async () => {
    vi.stubEnv("FOYER_ALLOW_LAN", "1");
    const date = (time) => new Date(time + 3600_000).toISOString().slice(0, 19).replace(/\D/g, "") + " +0100";
    const start = Date.now() - 30_000;
    const url = await listen((req, res) => {
      if (req.url === "/feed") return res.end('#EXTM3U\n#EXTINF:-1 tvg-id="eu" group-title="News, UK",Channel 1\nstream.ts');
      if (req.url === "/guide") return res.writeHead(200, { "Content-Encoding": "gzip" }).end(gzipSync(
        '<tv><programme channel="eu" start="' + date(start) + '" stop="' + date(start + 3600_000) + '"><title>Here &amp; now</title></programme></tv>'));
      if (req.url === "/stream.ts") return res.end("ts");
      res.writeHead(404).end();
    });
    const { send, read } = browser(await listen(createIptvHandler()));
    try {
      const { source } = await send("session", { kind: "m3u", url: url + "/feed", guideUrl: url + "/guide" });
      expect(source).toMatchObject({ guide: true, count: 1 });
      const { items } = await send("stations", {});
      const [{ id }] = items;
      expect(items[0]).toMatchObject({ group: "News, UK", format: "ts" });
      const { programmes } = await send("guide", { ids: [id] });
      expect(programmes[id][0]).toMatchObject({ title: "Here & now", start: Math.floor(start / 1000) });
      expect(await (await read("/api/iptv/stream/" + id + "/stream.ts")).text()).toBe("ts");
    } finally { await send("session", undefined, "DELETE"); }
  });
});

describe("Live TV provider groups", () => {
  it("pages 932 groups without losing duplicate stations or counting dividers", async () => {
    vi.stubEnv("FOYER_ALLOW_LAN", "1");
    const names = ["US| Metro ᴴᴰ/ᴿᴬᵂ ⁶⁰ᶠᵖˢ", "CA| SPORTS PPV ⱽᴵᴾ", "4K| RELAX ᵁᴴᴰ ³⁸⁴⁰ᴾ ☼"];
    const categories = Array.from({ length: 932 }, (_, i) => ({ category_id: i + 1, category_name: names[i] || "Group " + i }));
    const local = "US: MÉTRO NET [DETROIT MI]";
    const url = await listen((req, res) => {
      const action = new URL(req.url, url).searchParams.get("action");
      if (action === "get_live_categories") return res.end(JSON.stringify(categories));
      if (action === "get_live_streams") {
        const stations = Array.from({ length: 30_000 }, (_, i) => ({
          stream_id: i + 1, category_id: i < 293 ? 1 : 2 + (i - 293) % 931,
          name: i < 2 ? local : i === 2 ? "US: MÉTRO NET [TOLEDO OH]" : "Station " + (i + 1),
        }));
        stations.unshift({ stream_id: 30_001, name: "##### METRO ᴴᴰ/ᴿᴬᵂ ⁶⁰ᶠᵖˢ #####", category_id: 1 });
        return res.end(JSON.stringify(stations));
      }
      if (action === "get_short_epg") return res.end(JSON.stringify({ epg_listings: [] }));
      return res.end(JSON.stringify({ user_info: { auth: 1, status: "Active" } }));
    });
    const { send } = browser(await listen(createIptvHandler()));
    try {
      const { source } = await send("session", { kind: "xtream", url, username: "demo", password: "demo" });
      expect(source.count).toBe(30_000);
      expect(source.groups).toHaveLength(932);
      expect(source.groups[0]).toMatchObject({ name: names[0], region: "US", label: "Metro", quality: "HD/RAW 60fps", count: 293 });
      const matching = await send("stations", { region: "US", q: "DETROIT- MI   metronet 60 fps" });
      expect(matching.total).toBe(2);
      expect(matching.items.map(r => r.id)).toEqual(["1", "2"]);
      expect(matching.items[0]).toMatchObject({ variantCount: 2, variantIndex: 1 });
      expect((await send("stations", { ids: ["2"] })).items[0]).toMatchObject({ variantCount: 2, variantIndex: 2 });
      expect((await send("stations", { ids: ["3"] })).items[0].variantCount).toBeUndefined();
      expect(matching.items[0]).toMatchObject({ name: local, group: names[0], region: "US", label: "MÉTRO NET",
        location: "DETROIT MI", groupLabel: "Metro", groupId: "1", quality: "HD/RAW 60fps" });
      expect((await send("stations", { region: "US" })).total).toBe(293);
      expect((await send("stations", { region: "CA", ids: ["1"] })).total).toBe(0);
      expect((await send("stations", { q: "raw 60fps", group: "1", offset: 292 })).items[0].id).toBe("293");
      expect((await send("stations", { offset: 29999 })).items[0].id).toBe("30000");
      expect((await send("guide", { ids: ["30001"] })).programmes).toEqual({});
    } finally { await send("session", undefined, "DELETE"); }
  }, 15_000);

  it("retains separately selectable copies of identical M3U entries", async () => {
    vi.stubEnv("FOYER_ALLOW_LAN", "1");
    const feed = '#EXTINF:-1 tvg-id="metro" group-title="US| Local",US: METRO NEWS\n/metro.m3u8\n';
    const url = await listen((_, res) => res.end("#EXTM3U\n" + feed.repeat(3)));
    const { send } = browser(await listen(createIptvHandler()));
    try {
      const { source } = await send("session", { kind: "m3u", url });
      expect(source.count).toBe(3);
      const { items } = await send("stations", { group: source.groups[0].id });
      expect(new Set(items.map(s => s.id)).size).toBe(3);
      expect(items.map(s => s.variantIndex)).toEqual([1, 2, 3]);
      expect(items.every(s => s.variantCount === 3)).toBe(true);
    } finally { await send("session", undefined, "DELETE"); }
  });
});
