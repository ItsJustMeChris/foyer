import { afterEach, describe, expect, it, vi } from "vitest";
import lists from "../../../shared/fixtures/lists.json";
import matching from "../../../shared/fixtures/matching.json";
import type { Item } from "../plex/types.ts";
import { type Contents, layout, presets, readPack, writePack } from "./channels.ts";
import { fetchEntries, type ListEntry, locate, parseList } from "./lists.ts";
import { LibraryIndex } from "./matching.ts";
// @ts-expect-error plain JS module shared with the production server
import { fetchList, isPrivate, prepareIMDb } from "../../server/lists.mjs";

// These fixtures also drive the Mac app's tests, so both apps read and match lists the same way.
describe("list formats", () => {
  it.each(lists.cases)("$name", ({ body, expect: want }) => expect(parseList(JSON.stringify(body))).toEqual(want));
  it.each(lists.text)("$name", ({ body, expect: want }) => expect(parseList(body).map((e) => e.imdb)).toEqual(want));
  it.each(lists.feeds)("$name", ({ body, expect: want }) => expect(parseList(body)).toEqual(want));
  it("isn't held up by a feed of unclosed tags", () => { const from = performance.now(); parseList(`<rss>${"<item><title><category>x".repeat(60_000)}`); parseList(`<rss><item>${"<title>x".repeat(120_000)}`); expect(performance.now() - from).toBeLessThan(2000); });
  it.each(lists.urls)("$url", ({ url, provider, fetch }) => { const at = locate(url); expect([at?.provider, at?.fetch ?? null]).toEqual([provider, fetch]); });
  it("ignores text that isn't an address", () => { expect(locate("hello there")).toBeUndefined(); expect(locate("")).toBeUndefined(); });
});

describe("IMDb channels", () => {
  const list = locate("m.imdb.com/de/list/ls055592025/?ref_=share")!;
  const keys = { traktClientID: "", tmdbKey: "", region: "US", radarrURL: "", radarrKey: "" };
  const reply = (status: number, payload: unknown) => Response.json({ status, body: JSON.stringify(payload) });
  afterEach(() => { vi.unstubAllGlobals(); vi.useRealTimers(); });

  it("queues the canonical address once and reads the full combined feed in order", async () => {
    vi.useFakeTimers();
    const request = vi.fn()
      .mockResolvedValueOnce(reply(200, { status: "pending", combinedRoutePath: "/all/l/ls055592025", preview: [] }))
      .mockResolvedValueOnce(reply(503, {}))
      .mockResolvedValueOnce(reply(200, { titles: lists.imdb.titles }));
    vi.stubGlobal("fetch", request);
    const result = fetchEntries(list, keys);
    await vi.advanceTimersByTimeAsync(10_000);
    expect(await result).toEqual(lists.imdb.expect);
    const snapshot = { url: "https://watcharr.lunarwerx.com/all/l/ls055592025" };
    expect(request.mock.calls.map(([, init]) => JSON.parse(init.body))).toEqual([{ imdb: "https://www.imdb.com/list/ls055592025/" }, snapshot, snapshot]);
  });

  it("waits for a refreshing feed before caching the snapshot", async () => {
    vi.useFakeTimers();
    const request = vi.fn()
      .mockResolvedValueOnce(reply(200, { status: "ready", slug: "abc123", syncing: true, combinedRoutePath: "/all/l/ls055592025" }))
      .mockResolvedValueOnce(reply(200, { status: "ready", syncing: false }))
      .mockResolvedValueOnce(reply(200, { titles: lists.imdb.titles }));
    vi.stubGlobal("fetch", request);
    const result = fetchEntries(list, keys);
    await vi.advanceTimersByTimeAsync(10_000);
    expect(await result).toEqual(lists.imdb.expect);
    expect(JSON.parse(request.mock.calls[1]![1].body).url).toBe("https://watcharr.lunarwerx.com/api/feeds/abc123");
  });

  it.each([{ status: "error" }, { status: "ready", combinedRoutePath: "//example.com/" }])("rejects unavailable or invalid feeds", async (data) => {
    const request = vi.fn().mockResolvedValue(reply(200, data));
    vi.stubGlobal("fetch", request);
    await expect(fetchEntries(list, keys)).rejects.toThrow(/public/);
    expect(request).toHaveBeenCalledTimes(1);
  });
  it.each(["https://example.com/list/ls123/", "https://www.imdb.com/list/ls123/?key=unused", "https://www.imdb.com/title/tt1234567/"])("only sends canonical public list addresses, rejecting %s", (url) => expect(prepareIMDb(url)).rejects.toThrow(/IMDb/));
});

const index = new LibraryIndex(matching.library.map(({ guids, ...i }) => ({ ...i, key: "", Guid: guids.map((id) => ({ id })) }) as Item));
describe("matching", () => {
  it.each(matching.cases)("$name", ({ entries, expect: want }) => expect(index.match(entries as ListEntry[]).map((i) => i.ratingKey)).toEqual(want));
  it.each(matching.studios)("studios $names", ({ names, expect: want }) => expect(index.studios(names).map((i) => i.ratingKey)).toEqual(want));
});

describe("channels", () => {
  it("every preset survives a round trip through a pack", () => { expect(presets.length).toBeGreaterThan(5); expect(readPack(writePack(presets))).toEqual(presets); });
  it("drops what it doesn't understand in a pack", () => {
    const [c] = readPack(JSON.stringify({ channels: [{ id: "x", name: "X", accent: "red;}", sources: [{ type: "evil", url: "x" }, { type: "studio", names: ["A", 4] }] }, { name: "no id" }] }));
    expect(c).toMatchObject({ accent: "#8AB4FF", sources: [{ type: "studio", names: ["A"] }] });
    expect(() => readPack("[]")).toThrow();
  });
  it("leaves out empty rows", () => {
    const contents: Contents = { items: index.items.slice(0, 2), ranked: [], missing: [], errors: [] };
    expect(layout(presets[0]!, contents, []).rows.map((r) => r.title)).toEqual(["Series", "Films"]);
  });
});

describe("list proxy", () => {
  it.each(["127.0.0.1", "10.1.2.3", "192.168.1.5", "172.20.0.1", "169.254.169.254", "100.100.1.1", "::1", "::", "fd00::1", "fe80::1", "::ffff:127.0.0.1", "::ffff:7f00:1", "0.0.0.0"])("treats %s as private", (a) => expect(isPrivate(a)).toBe(true));
  it.each(["1.1.1.1", "172.32.0.1", "2606:4700::1111"])("treats %s as public", (a) => expect(isPrivate(a)).toBe(false));
  it.each(["http://127.0.0.1:32499/identity", "http://localhost:32499/", "http://[::1]/", "http://0x7f000001/", "file:///etc/passwd"])("refuses %s", (u) => expect(fetchList(u)).rejects.toThrow(/private|http/));
});
