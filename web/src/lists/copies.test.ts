import { describe, expect, it } from "vitest";
import data from "../../../shared/fixtures/copies.json";
import type { Hub, Item, Media } from "../plex/types.ts";
import { indexed, mergeHubs, type Preference, preferences, qualityLabel, qualityOf, rank } from "./copies.ts";
import { LibraryIndex } from "./matching.ts";

// These cases also drive the Mac app's tests.
describe("quality", () => {
  it.each(data.quality)("$name", ({ media, library, label }) => expect(qualityLabel(qualityOf(media as unknown as Media, library)) ?? null).toBe(label));
  const copies = data.order.copies.map((c) => ({ id: c.id, q: qualityOf(c.media as unknown as Media, c.library) }));
  it.each(preferences.map((p) => p.id))("prefers %s", (id: Preference) => {
    expect(rank(copies, id, (c) => c.q).map((c) => c.id)).toEqual(data.order[id]);
    expect(rank(copies.toReversed(), id, (c) => c.q).map((c) => c.id)).toEqual(data.order[id]);
  });
});

describe("merging copies", () => {
  const { sections, ...m } = data.merge, library = (m.library as unknown as Item[]).map((i) => indexed(i, sections[String(i.librarySectionID) as keyof typeof sections]));
  const item = (key: string) => library.find((i) => i.ratingKey === key)!, keys = (items: Item[]) => items.map((i) => i.ratingKey), index = new LibraryIndex(library, "best");
  it("lists each title once", () => { expect(library.some((i) => i.Media)).toBe(false); expect(keys(index.items)).toEqual(m.titles); });
  it("finds every copy from any of them", () => { for (const [key, want] of Object.entries(m.copies)) { expect(keys(index.copies(item(key)))).toEqual(want); expect(index.get(key)?.ratingKey).toBe(want[0]); } });
  it("says how good the best copy is", () => { for (const [key, want] of Object.entries(m.quality)) { const q = index.quality(item(key)); expect((q && qualityLabel(q)) ?? null).toBe(want); } });
  it("drops repeats from rows", () => expect(keys(index.unique(m.unique.of.map(item)))).toEqual(m.unique.expect));
  it("matches a list to one copy", () => expect(keys(index.match(m.match.entries))).toEqual(m.match.expect));
  it("leaves copies apart when asked to", () => { const apart = new LibraryIndex(library); expect(apart.items).toHaveLength(library.length); expect(apart.unique(library)).toHaveLength(library.length); expect(qualityLabel(apart.quality(item("1"))!)).toBe("1080p"); });
  it("turns one recent row per library into one row", () => {
    const hub = (id: string, type: string, added: number[]) => ({ hubIdentifier: id, title: id, key: `/${id}`, Metadata: added.map((n) => ({ ratingKey: `${id}${n}`, type, title: "T", guid: `plex://movie/${n}`, addedAt: n })) }) as unknown as Hub;
    const rows = mergeHubs([hub("movie.recentlyadded.1", "movie", [9, 3]), hub("movie.genre", "movie", [3]), hub("movie.recentlyadded.4", "movie", [9, 5]), hub("tv.recentlyadded.2", "show", [2])], (i) => new LibraryIndex([], "best").unique(i));
    expect(rows.map((r) => r.title)).toEqual(["Recently added films", "movie.genre", "Recently added series"]);
    expect(rows[0]!.Metadata!.map((i) => i.addedAt)).toEqual([9, 5, 3]); expect(rows[0]!.keys).toHaveLength(2);
  });
});
