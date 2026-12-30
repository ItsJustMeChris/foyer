import type { FilterValue, Hub, Item, Kind, Section, Stream } from "../plex/types.ts";
import type { Cue, Request } from "../player/source.ts";

export const providers = {
  plex: { name: "Plex", available: true },
  kino: { name: "Kino.watch", available: true },
  emby: { name: "Emby", available: false },
  jellyfin: { name: "Jellyfin", available: false },
} as const;
export type ProviderID = keyof typeof providers;
export type Timeline = "playing" | "paused" | "buffering" | "stopped";
export type Filters = Record<string, string | number | undefined>;

/** A signed-in catalogue. Personal media servers can also offer indexing and library management. */
export interface MediaProvider {
  readonly provider: ProviderID;
  readonly id: string;
  readonly name: string;
  readonly local: boolean;
  readonly personal?: PersonalLibrary;
  readonly transcode?: TranscodeService;
  readonly pageSize: number;
  source(request: Request): Promise<string>;
  image(path: string | undefined, width: number, height: number, fit?: boolean): string | undefined;
  sections(): Promise<Section[]>;
  home(): Promise<Hub[]>;
  sectionHubs(section: string): Promise<Hub[]>;
  continueWatching(): Promise<Item[]>;
  items(section: string, kind: Kind, query: Filters, start: number, size: number): Promise<{ items: Item[]; total: number }>;
  item(key: string): Promise<Item>;
  related(key: string): Promise<Hub[]>;
  children(key: string): Promise<Item[]>;
  search(query: string, signal?: AbortSignal): Promise<Hub[]>;
  next(item: Item): Promise<Item | undefined>;
  report(item: Item, state: Timeline, time: number, session: string, keepalive: boolean): Promise<void>;
}

export interface PersonalLibrary {
  filterValues(section: string, filter: string, kind: Kind): Promise<FilterValue[]>;
  collections(section: string): Promise<Item[]>;
  collectionItems(key: string): Promise<Item[]>;
  playlists(): Promise<Item[]>;
  playlistItems(key: string): Promise<Item[]>;
  atAll(keys: string[]): Promise<Item[]>;
  person(id: string): Promise<Item[]>;
  sameTitle(guid: string, kind: Kind): Promise<Item[]>;
  details(keys: string[]): Promise<Item[]>;
  setWatched(on: boolean, key: string): Promise<void>;
  removeFromContinueWatching(key: string): Promise<void>;
}

export interface TranscodeService {
  selectStreams(part: number, audio?: number, subtitle?: number): Promise<void>;
  stop(session: string): Promise<void>;
  thumbnail(part: number, at: number): string;
  cues(stream: Stream, request: Request, found: (cues: Cue[]) => void, signal: AbortSignal): Promise<void>;
}
