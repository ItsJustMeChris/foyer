import type { Programme } from "./api.ts";

export type Layout = "cards" | "guide" | "drawer";

// Keep the document small even when an account has tens of thousands of stations.
export function viewport(layout: Layout, width: number, height: number, top: number) {
  const cards = layout === "cards" && width >= 620;
  const columns = cards ? Math.min(7, Math.max(3, Math.floor((width + 16) / 265))) : 1;
  const row = cards ? Math.ceil(((width + 16) / columns - 16) * 9 / 16) + 74 : layout === "guide" ? 66 : 84;
  const first = Math.max(0, Math.floor(top / row) - 1);
  const end = Math.ceil((top + height) / row) + 1;
  return {columns, row, from: first * columns, to: Math.min(end * columns, first * columns + 64)};
}

export function guideStart(now: number) {
  const date = new Date(now * 1000);
  return now - date.getMinutes() * 60 - date.getSeconds() - date.getMilliseconds() / 1000;
}

/** Cut the programme at both boundaries, preserving gaps in a sparse schedule. */
export function blocks(list: Programme[], start: number, hours: number) {
  const span = hours * 3600;
  return list.filter(p => p.start < start + span && p.end > start).map(p => {
    const from = Math.max(0, p.start - start), to = Math.min(span, p.end - start);
    return {programme: p, left: from / span * 100, width: (to - from) / span * 100};
  });
}
