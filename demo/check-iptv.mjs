// Optional end-to-end check. From demo/ after npm install and npm run prepare-media:
//   node check-iptv.mjs          (Xtream Codes)
//   node check-iptv.mjs --heavy   (large compressed Xtream records, slow EPG)
//   node check-iptv.mjs --m3u    (same 30k stations with M3U + XMLTV)
import assert from "node:assert/strict";
import { spawn } from "node:child_process";
import { once } from "node:events";
import { existsSync } from "node:fs";
import { createServer } from "node:net";

const host = "127.0.0.1", m3u = process.argv.includes("--m3u"), children = [];
const heavy = process.argv.includes("--heavy") && !m3u;
if (!existsSync(new URL(".cache/media/hls/index.m3u8", import.meta.url))) throw Error("Run npm run prepare-media in demo/ first.");

async function start(file, options) {
  const child = spawn(process.execPath, [file], {
    cwd: new URL(".", import.meta.url), env: { HOST: host, ...options }, stdio: ["ignore", "pipe", "inherit"],
  });
  children.push(child);
  return Promise.race([
    once(child.stdout, "data", { signal: AbortSignal.timeout(10_000) }).then(([line]) => line.toString()),
    once(child, "exit").then(() => { throw Error(file + " exited before startup"); }),
  ]);
}

const timings = [];
try {
  const banner = await start("iptv.mjs", { PORT: "0", STATIONS: "30000", HEAVY: heavy ? "1" : "0" });
  const demo = banner.match(/http:\/\/127\.0\.0\.1:\d+/)[0];
  const stats = async () => (await fetch(demo + "/stats")).json();
  // The production server prints its configured port. Reserve a free port before launch.
  const probe = createServer().listen(0, host);
  await once(probe, "listening");
  const { port } = probe.address();
  await new Promise(resolve => probe.close(resolve));
  await start("../web/server/index.mjs", { PORT: String(port), FOYER_ALLOW_LAN: "1" });
  const origin = "http://" + host + ":" + port, headers = { origin, "Content-Type": "application/json" };

  async function request(label, path, data, method = data ? "POST" : "GET") {
    const start = performance.now();
    const res = await fetch(origin + "/api/iptv/" + path, {
      method, headers, body: JSON.stringify(data), redirect: "error", signal: AbortSignal.timeout(60_000),
    });
    const bytes = Buffer.from(await res.arrayBuffer());
    timings.push({ request: label, ms: +(performance.now() - start).toFixed(1), responseBytes: bytes.length });
    assert.equal(res.status, 200, label + " " + res.status);
    if (path === "session" && method === "POST") headers.cookie = res.headers.get("set-cookie").split(";")[0];
    return res.headers.get("content-type").includes("application/json") ? JSON.parse(bytes) : bytes;
  }
  const auth = "?username=demo&password=demo";
  let checking = heavy;
  const probes = [];
  const health = (async () => {
    while (checking) {
      const t = performance.now();
      const res = await fetch(origin + "/healthz", {signal: AbortSignal.timeout(3000)});
      assert.equal(await res.text(), "ok");
      probes.push(performance.now() - t);
      await new Promise(done => setTimeout(done, 40));
    }
  })();
  const { source } = await request("Import " + (m3u ? "M3U + XMLTV" : "Xtream"), "session", m3u
    ? { kind: "m3u", url: demo + "/get.php" + auth, guideUrl: demo + "/xmltv.php" + auth }
    : { kind: "xtream", url: demo, username: "demo", password: "demo" })
    .finally(() => { checking = false; });
  await health;
  if (heavy) {
    assert.ok((await stats()).catalogueBytes >= 80 * 1024 * 1024);
    console.log("Health checks during import", probes.length, "slowest (ms)", Math.max(...probes).toFixed(1));
  }
  assert.equal(source.count, 30_000);
  assert.equal(source.groups.length, 100);
  const limit = 60;
  const first = await request("First page", "stations", { limit });
  const last = await request("Last page", "stations", { offset: source.count - limit, limit });
  assert.equal(first.items.length, limit);
  assert.equal(last.items.length, limit);
  const atlas = first.items[0], horizon = last.items.at(-1);
  assert.equal(atlas.name, "Atlas");
  assert.equal(horizon.name, "Last Horizon 30000");
  const group = source.groups.find(g => g.name === atlas.group);
  const category = await request("Group", "stations", { group: group.id, limit });
  assert.equal(category.total, 300);
  assert.ok(category.items.every(row => row.group === atlas.group));
  const saved = [atlas.id, horizon.id];
  const favourites = await request("Favourites", "stations", { ids: saved });
  assert.deepEqual(favourites.items.map(row => row.id), saved);
  for (const [q, count] of [["last horizon", 1], ["Mexico", 3000], ["日本", 3000], ["City Classics", 265], ["No such station", 0]]) {
    const result = await request("Search " + q, "stations", { q, limit });
    assert.equal(result.total, count);
    assert.equal(result.items.length, Math.min(count, limit));
    if (count === 1) assert.equal(result.items[0].id, horizon.id);
  }
  const before = await stats();
  assert.equal(before.epg + before.playback + before.segments + before.logos + before.images, 0);
  assert.equal(before.streams + before.playlists, 1);
  const ids = first.items.slice(0, 12).map(s => s.id);
  for (const label of ["Guide (12 stations)", "Guide repeat"]) {
    const { programmes } = await request(label, "guide", { ids });
    assert.equal(Object.keys(programmes).length, ids.length);
    assert.ok(ids.every(id => programmes[id].length));
    assert.equal((await stats()).epg, m3u ? 0 : ids.length);
  }

  if (heavy) assert.ok((await stats()).maxGuideConcurrency <= 4);
  const manifest = (await request("HLS playlist", "stream/" + horizon.id + "/index.m3u8")).toString();
  assert.match(manifest, /^#EXTM3U/);
  const asset = manifest.split("\n").find(line => line && !line.startsWith("#"));
  assert.match(asset, /^\/api\/iptv\/asset\//);
  const segment = await request("HLS segment", asset.slice("/api/iptv/".length));
  assert.equal(segment[0], 0x47);
  assert.equal(segment.length % 188, 0);
  await request("Remove source", "session", undefined, "DELETE");
  assert.equal((await request("Check removal", "session")).source, null);
  console.table(timings);
  console.log("Provider requests", await stats());
} finally {
  for (const child of children) child.kill();
}
