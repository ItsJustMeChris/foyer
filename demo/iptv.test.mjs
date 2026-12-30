// Run with node --test iptv.test.mjs. No provider or existing server required.
import assert from "node:assert/strict";
import { spawn } from "node:child_process";
import { once } from "node:events";
import { existsSync } from "node:fs";
import test from "node:test";

test("30k account, programme guides and local live stream", { timeout: 30000 }, async t => {
  const server = spawn(process.execPath, ["iptv.mjs"], {
    cwd: new URL(".", import.meta.url), env: { ...process.env, PORT: "0", STATIONS: "30000" },
    stdio: ["ignore", "pipe", "inherit"],
  });
  t.after(() => server.kill());
  const [first] = await once(server.stdout, "data");
  const base = first.toString().match(/http:\/\/127\.0\.0\.1:\d+/)[0];
  const auth = "?username=demo&password=demo";
  const api = async action => (await fetch(base + "/player_api.php" + auth + "&action=" + action)).json();
  assert.equal((await api("")).user_info.auth, 1);
  assert.equal((await api("get_live_categories")).length, 100);
  const rows = await api("get_live_streams");
  assert.equal(rows.length, 30_000);
  assert.equal(new Set(rows.map(r => String(r.stream_id))).size, 30_000);
  assert.equal(rows[0].name, "Atlas");
  assert.equal(rows.at(-1).name, "Last Horizon 30000");
  assert.equal((await api("get_live_streams&category_id=100")).length, 300);
  assert.equal((await (await fetch(base + "/stats")).json()).epg, 0);

  const guide = await api("get_short_epg&stream_id=1&limit=3");
  assert.equal(guide.epg_listings.length, 3);
  const [now, next] = guide.epg_listings;
  assert.equal(now.channel_id, rows[0].epg_channel_id);
  assert.ok(Buffer.from(now.title, "base64").toString());
  assert.equal(now.stop_timestamp, next.start_timestamp);
  assert.equal(now.image, base + "/art/1.jpg");
  assert.equal((await api("get_short_epg&stream_id=89")).epg_listings.length, 0);

  const playlist = await (await fetch(base + "/get.php" + auth)).text();
  assert.equal(playlist.match(/^#EXTINF:/gm).length, 30_000);
  const last = base + "/live/demo/demo/30000.m3u8";
  assert.ok(playlist.trim().endsWith(last));
  const xml = await (await fetch(base + "/xmltv.php" + auth)).text();
  assert.equal(xml.match(/<channel /g).length, 30_000);
  assert.equal(xml.match(/<programme /g).length, 88_989);
  assert.ok(xml.includes('<icon src="' + now.image + '"/>'));

  if (!existsSync(new URL(".cache/media/hls/index.m3u8", import.meta.url))) {
    t.diagnostic("Skipped media checks. Run npm run prepare-media to generate HLS.");
    return;
  }
  const manifest = await (await fetch(last)).text();
  assert.match(manifest, /#EXT-X-MEDIA-SEQUENCE:\d+/);
  assert.doesNotMatch(manifest, /#EXT-X-ENDLIST/);
  const segment = manifest.split("\n").find(line => line.startsWith("segments/"));
  const bytes = await (await fetch(new URL(segment, last))).arrayBuffer();
  assert.equal(new Uint8Array(bytes)[0], 0x47); // MPEG-TS sync byte
});
