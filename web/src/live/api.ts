import { useQueries, useQuery } from "@tanstack/react-query";
import { useEffect, useRef, useState } from "react";

interface FeedLabel { label?: string; region?: string; quality?: string }
export interface Group extends FeedLabel { id: string; name: string; count: number }
export interface Source {
  id: string;
  kind: "xtream" | "m3u";
  name: string;
  count: number;
  groups: Group[];
  guide: boolean;
}
export interface Station extends FeedLabel {
  id: string;
  number: string;
  name: string;
  group: string;
  groupLabel?: string;
  location?: string;
  variantIndex?: number;
  variantCount?: number;
  logo?: string;
  format?: "hls" | "ts" | "file";
}
export interface Programme { title: string; start: number; end: number; description?: string; image?: string }
export interface Filter { region?: string; group?: string; q?: string; ids?: string[] }
export interface Page { items: Station[]; total: number }
export type Schedule = Record<string, Programme[]>;
export type Status = { source: Source | null };

export async function request<T>(path: string, body?: object, signal?: AbortSignal, method = body ? "POST" : "GET"): Promise<T> {
  const res = await fetch("/api/iptv/" + path, { method, body: body && JSON.stringify(body), signal,
    headers: { "Content-Type": "application/json" }, cache: "no-store", credentials: "same-origin" });
  const data = res.status === 204 ? {} : await res.json().catch(() => null);
  if (!res.ok || !data) {
    if (res.status === 401 && !["session", "refresh"].includes(path)) window.dispatchEvent(new Event("foyer:live-expired"));
    throw new Error(data?.error || "Cannot reach Live TV. Check the Foyer server and try again.");
  }
  return data;
}

// Keep established abbreviations intact while easing the all-caps provider lists.
export function displayName(s: string) {
  if (s !== s.toUpperCase()) return s;
  return s.replace(/\b[A-Z]{4,}\b/g, w => /^(ESPN|CNBC|MSNBC|HDTV|BEIN|WWE|CCTV|CBBC|TSN|NFL|NCAA|NASA|MOTOGP)$/.test(w)
    ? w : w[0] + w.slice(1).toLowerCase());
}
export const time = (seconds: number) => new Date(seconds * 1000).toLocaleTimeString([], { hour: "numeric", minute: "2-digit" });
export const current = (list: Programme[] | undefined, now: number) => list?.find(p => p.start <= now && p.end > now);
export function useDebounce<T>(value: T, ms: number) {
  const [settled, set] = useState(value);
  useEffect(() => { const timer = setTimeout(() => set(value), ms); return () => clearTimeout(timer); }, [value, ms]);
  return settled;
}

export const PAGE = 64;
export function useStations(source: Source, filter: Filter, offset: number, active = true) {
  return useQuery({
    queryKey: ["live", source.id, "stations", filter, offset],
    queryFn: ({signal}) => request<Page>("stations", {...filter, offset, limit: PAGE}, signal),
    staleTime: 60_000, gcTime: 30_000, retry: false, enabled: active,
  });
}

/** Split into short batches so that one slow channel doesn't delay the whole screen.
 * Discard intermediate windows while the scrollbar thumb is moving. */
export function useGuide(source: Source, ids: string[]) {
  const key = useDebounce(JSON.stringify(ids), 150);
  const settled: string[] = JSON.parse(key);
  const batches: string[][] = [];
  if (source.guide) for (let i = 0; i < settled.length; i += 6) batches.push(settled.slice(i, i + 6));
  const results = useQueries({ queries: batches.map(batch => ({
    queryKey: ["live", source.id, "guide", batch],
    queryFn: ({signal}: {signal: AbortSignal}) => request<{programmes: Schedule}>("guide", {ids: batch}, signal),
    staleTime: 90_000, gcTime: 45_000, refetchInterval: 120_000, retry: false,
  })) });
  // Keep overlapping rows painted as the six-station batches change boundaries.
  const previous = useRef<Schedule>(Object.create(null));
  const guide: Schedule = Object.create(null);
  for (const id of ids) if (previous.current[id]) guide[id] = previous.current[id];
  for (const q of results) if (q.data) Object.assign(guide, q.data.programmes);
  useEffect(() => { previous.current = guide; });
  return { guide, failed: results.some(q => q.isError), loading: results.some(q => q.isLoading) };
}
