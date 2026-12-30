import { describe, expect, it } from "vitest";
import data from "../../../shared/fixtures/browse.json";
import type { Item } from "../plex/types.ts";
import { browseRows, inSection, standing } from "./browse.ts";
import { indexed } from "./copies.ts";
import { LibraryIndex } from "./matching.ts";

// These cases also drive the Mac app's tests.
const libraries = data.libraries as unknown as Record<string, Item[]>;
describe("browse rows", () => {
  it.each(data.cases)("$name", ({ library, day, rows }) => expect(browseRows(libraries[library]!.map((i) => indexed(i, "")), day).map((r) => ({ id: r.id, title: r.title, items: r.items.map((i) => i.ratingKey), all: r.all.length }))).toEqual(rows));
  it("doesn't trust a lone perfect score", () => {
    const film = (rating?: number, audienceRating?: number) => standing({ type: "movie", rating, audienceRating } as Item);
    expect(film(undefined, 10)).toBe(0); expect(film(undefined, 9)).toBe(7.5); expect(film(9, 8)).toBe(8); expect(film()).toBe(0);
  });
  it("shows each library its own copy", () => {
    const copy = (ratingKey: string, librarySectionID: string, n: number) => ({ ratingKey, type: "movie", title: "T", guid: `plex://movie/${n}`, librarySectionID }) as unknown as Item;
    const all = [copy("1", "1", 1), copy("2", "4", 1), copy("3", "1", 2)], keys = (i: LibraryIndex, s: string) => inSection(i, s).map((x) => x.ratingKey);
    expect(keys(new LibraryIndex(all, "best"), "1")).toEqual(["1", "3"]); expect(keys(new LibraryIndex(all, "best"), "4")).toEqual(["2"]); expect(keys(new LibraryIndex(all), "4")).toEqual(["2"]);
  });
});
