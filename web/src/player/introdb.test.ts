import { afterEach, expect, it, vi } from "vitest";
import cases from "../../../shared/fixtures/intros.json";
import type { Item, Marker } from "../plex/types.ts";
import { activeMarker, fetchIntros, introMarkers, introURL } from "./introdb.ts";

afterEach(() => vi.unstubAllGlobals());

it.each(cases)("$name", ({ item, series, query, response, expected }) => {
  const url = introURL(item as Item, series as Item | undefined, item.duration);
  expect(url).toEqual(query ? "https://api.theintrodb.org/v4/media?" + query : undefined);
  if (url) expect(introMarkers(url, response).map((m) => [m.startTimeOffset, m.endTimeOffset])).toEqual(expected);
});

it("honours a server intro, leaves credits intact, and reappears after a rewind", () => {
  const intro: Marker = { type: "intro", startTimeOffset: 10000, endTimeOffset: 40000 };
  const credits: Marker = { type: "credits", startTimeOffset: 100000, endTimeOffset: 145000, final: true };
  const movie = { ...cases[1]!.item, Marker: [intro, credits] } as Item;
  expect(introURL(movie, undefined, 7200000)).toBeUndefined();
  const at = (ms: number) => activeMarker(movie, [], ms, 145000);
  expect(at(9999)).toBeUndefined();
  expect(at(10000)).toBe(intro);
  expect(at(40000)).toBeUndefined();
  expect(at(100000)).toBe(credits);
  expect(at(39999)).toBe(intro);
  expect(activeMarker(movie, [], 30000, 35000)).toBeUndefined();
});

it("handles a missing match and leaves credentials out of the lookup", async () => {
  const stub = vi.fn().mockResolvedValueOnce(new Response(null, { status: 404 }));
  vi.stubGlobal("fetch", stub);
  const url = introURL(cases[1]!.item as Item, undefined, 7200000)!;
  expect(await fetchIntros(url, new AbortController().signal)).toEqual([]);
  expect(stub).toHaveBeenCalledWith(url, expect.objectContaining({ credentials: "omit", referrerPolicy: "no-referrer" }));
});
