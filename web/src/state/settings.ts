import type { Quality } from "../player/source.ts";
import type { Preference } from "../lists/copies.ts";
import type { Credentials } from "../lists/lists.ts";
import { type Channel, presets } from "../lists/channels.ts";
import { createStore } from "./store.ts";

export interface Settings extends Credentials { channels: Channel[]; quality: Quality; intros: boolean; autoplay: boolean; subtitleScale: number; volume: number; mergeCopies: boolean; prefer: Preference; presetLists: number;
  useIntroDB: boolean;
  /** The view last used in each library, by server and library. */
  libraryViews: Record<string, string> }
const region = new Intl.Locale(navigator.language).region ?? "US";
export const settings = createStore<Settings>({ channels: presets, traktClientID: "", tmdbKey: "", region, radarrURL: "", radarrKey: "", quality: "original", intros: true, useIntroDB: true, autoplay: true, subtitleScale: 1, volume: 1, mergeCopies: true, prefer: "best", presetLists: 0, libraryViews: {} }, "foyer.settings");
// Built-in channels gained lists after people had saved theirs. Add those once, so removing one sticks.
if (settings.get().presetLists < 2) settings.set({ presetLists: 2, channels: settings.get().channels.map((c) => {
  const have = new Set(c.sources.map((s) => JSON.stringify(s))), more = presets.find((p) => p.id === c.id)?.sources.filter((s) => s.type === "list" && !have.has(JSON.stringify(s))) ?? [];
  return more.length ? { ...c, sources: [...c.sources, ...more] } : c;
}) });
export function saveChannel(channel: Channel) {
  const { channels } = settings.get(), known = channels.some((c) => c.id === channel.id);
  settings.set({ channels: known ? channels.map((c) => (c.id === channel.id ? channel : c)) : [...channels, channel] });
}
