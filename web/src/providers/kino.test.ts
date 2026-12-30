import { afterEach, describe, expect, it, vi } from "vitest";
import { createServer } from "node:http";
import type { AddressInfo } from "node:net";
import data from "../../../shared/fixtures/kino.json";
import { KinoProvider } from "./kino.ts";
import { providers, type MediaProvider } from "./provider.ts";
import { Server } from "../plex/api.ts";
// @ts-expect-error plain JS in the server
import { createKinoHandler } from "../../server/kino.mjs";

describe("provider adapters", () => {
  afterEach(() => { vi.unstubAllGlobals(); });

  it("keeps personal library features on Plex and placeholders inactive", () => {
    const plex: MediaProvider = new Server("test", "Test", "https://example.com", "test", true);
    const kino: MediaProvider = new KinoProvider();
    expect(plex.personal).toBe(plex);
    expect(kino.personal).toBeUndefined();
    expect(Object.keys(providers).filter((id) => !providers[id as keyof typeof providers].available)).toEqual(["emby","jellyfin"]);
  });

  it("maps full titles, versions, episodes and play times without Plex calls", async () => {
    const calls: Record<string, unknown>[] = [];
    vi.stubGlobal("fetch", async (url: string, init: RequestInit) => {
      expect(url).toBe("/api/kino");
      const input = JSON.parse(String(init.body));
      calls.push(input);
      if (input.action === "item") return Response.json({ item: input.id === "42" ? data.film : data.show });
      if (input.action === "links") return Response.json(data.links);
      return Response.json({ items: [data.film, data.show], pagination: { total: 53 } });
    });
    const kino: MediaProvider = new KinoProvider();
    const film = await kino.item("kino-42");
    expect(film).toMatchObject({ title: "Orchard", duration: 7200000, viewOffset: 81000, Guid: [{ id: "imdb://tt0012345" }] });
    expect(film.Media?.map((m) => m.container)).toEqual(["hls", "hls"]);
    expect((await kino.search("rain")).map((h) => h.title)).toEqual(["Films","Series"]);
    expect((await kino.items("movie","movie", { sort: "titleSort" },40,40)).total).toBe(53);
    expect(calls.at(-1)).toMatchObject({ action: "items", sort: "title", page: 2 });
    expect((await kino.children("kino-88")).map((s) => s.index)).toEqual([1,3]);
    const show = await kino.item("kino-88");
    expect(show.OnDeck?.Metadata).toMatchObject([{ ratingKey: "kino-88-s1-e2", viewOffset: 120000 }]);
    const second = await kino.item("kino-88-s1-e2");
    expect(second.Media?.[0]?.Part?.[0]?.key).toBe("https://video.example/episode.m3u8");
    expect((await kino.next(second))?.ratingKey).toBe("kino-88-s3-e1");
    await kino.report(second, "stopped", 146000, "unused", true);
    expect(calls.at(-1)).toMatchObject({ action: "progress", id: "88", season: "1", video: "2", time: 146 });
    await expect(kino.item("unknown")).rejects.toThrow();
  });
});

it("keeps the device credential on the server, rotates tokens once and signs out", async () => {
  let time = 0, polls = 0, rotations = 0;
  const request = async (url: string, init: { body?: URLSearchParams }) => {
    const path = new URL(url);
    expect(path.hostname).toBe("api.service-kp.com");
    const grant = init.body?.get("grant_type");
    if (grant) expect(init.body?.get("client_secret")).toBe("test-only-secret");
    if (grant === "device_code") return Response.json({ code: "private-test-code", user_code: "DISPLAY", verification_uri: "https://example.com/device", interval: 2, expires_in: 120 });
    if (grant === "device_token") {
      expect(init.body?.get("code")).toBe("private-test-code");
      if (++polls === 1) return Response.json({ error: "authorization_pending" }, { status: 400 });
      return Response.json({ access_token: "first-test", refresh_token: "refresh-test", expires_in: 3600 });
    }
    if (grant === "refresh_token") {
      rotations++;
      expect(init.body?.get("refresh_token")).toBe("refresh-test");
      return Response.json({ access_token: "second-test", refresh_token: "next-test", expires_in: 3600 });
    }
    if (path.pathname === "/v1/device/notify") return Response.json({});
    expect(path.searchParams.get("access_token")).toBe("second-test");
    return Response.json({ items: [data.film] });
  };
  const env = { FOYER_KINO_CLIENT_ID: "test-client", FOYER_KINO_CLIENT_SECRET: "test-only-secret" };
  const server = createServer(createKinoHandler({ request, env, now: () => time }));
  await new Promise<void>((done) => server.listen(0, "127.0.0.1", done));
  let cookie = "";
  const send = async (action: string) => {
    const response = await fetch("http://127.0.0.1:" + (server.address() as AddressInfo).port + "/api/kino", { method: "POST", headers: { cookie, "Content-Type": "application/json" }, body: JSON.stringify({ action }) });
    const set = response.headers.get("set-cookie");
    if (set) { expect(set).toContain("HttpOnly"); cookie = set.split(";")[0]!; }
    return { status: response.status, ...await response.json() };
  };
  try {
    expect((await send("session")).status).toBe(401);
    expect(await send("device")).toEqual({ status: 200, interval: 2, code: "DISPLAY", url: "https://kino.watch/device" });
    await send("poll"); expect(polls).toBe(0);
    time += 2000; expect((await send("poll")).ready).toBeUndefined();
    time += 2000; expect(await send("poll")).toEqual({ status: 200, ready: true });
    time += 3600000;
    const result = await Promise.all([send("popular"), send("movies")]);
    expect(result[0].items).toEqual([data.film]);
    expect(rotations).toBe(1);
    expect((await send("unsupported")).status).toBe(400);
    await send("logout");
    expect((await send("session")).status).toBe(401);
  } finally { server.close(); }
});
