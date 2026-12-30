import { afterEach, beforeEach, expect, it, vi } from "vitest";
import type { Media, Part, Stream, Item } from "../plex/types.ts";
import type { PlexProvider } from "../plex/api.ts";
import { canRemux, firstMethod, localMethod, plexMethod, sourceURL, transcodeQuery, type Request } from "./source.ts";

const video: Stream = { id: 1, streamType: 1, codec: "hevc", bitDepth: 10 };
const audio: Stream = { id: 4, streamType: 2, codec: "truehd", channels: 8 };
const part: Part = { id: 2, key: "/library/parts/2/test.mkv", container: "mkv", Stream: [video, audio] };
const media: Media = { id: 3, Part: [part] };
const request: Request = { item: {ratingKey: "1", Media:[media]} as Item, media:0, method:"browser", quality:"original", session:"fake", burn:false };
beforeEach(() => {
  vi.stubGlobal("window", {MediaSource: {isTypeSupported: () => true}});
  vi.stubGlobal("document", {createElement: () => ({canPlayType: () => "probably"})});
});
afterEach(() => vi.unstubAllGlobals());

it("opens the original MKV part without consulting the Plex transcoder", async () => {
  const get = vi.fn();
  const provider = { url: (path: string) => path, get } as unknown as PlexProvider;
  expect(firstMethod(media, part, "original", audio, false)).toBe("browser");
  expect(await sourceURL(provider,request)).toBe(part.key);
  expect(get).not.toHaveBeenCalled();
  expect(localMethod("browser")).toBe(true);
  expect(localMethod("repackage")).toBe(false);
});

it("keeps ordinary MP4 playback native and supports alternate audio via local repackaging", () => {
  const aac = {...audio,id:2,codec:"aac"};
  const mp4 = {...part,container:"mp4",Stream:[video,aac,audio]};
  expect(firstMethod(media, mp4, "original", aac, false)).toBe("direct");
  expect(firstMethod(media, mp4, "original", audio, false)).toBe("browser");
  expect(firstMethod(media, part, "720", audio, false)).toBe("convert");
  expect(firstMethod(media, part, "original", audio, true)).toBe("convert");
});

it("avoids treating a Dolby Vision 5 stream as ordinary HEVC", () => {
  const dv = {...part,Stream:[{...video,DOVIProfile:5},audio]};
  expect(canRemux(media,dv)).toBe(false);
  expect(plexMethod(media,dv)).toBe("convert");
  expect(transcodeQuery({local:true} as PlexProvider,{...request,method:"convert"}).directStream).toBe(0);
});

it("supports managed Media Source and declines local remuxing if neither API is available", () => {
  vi.stubGlobal("window", { ManagedMediaSource: { isTypeSupported: () => true } });
  expect(canRemux(media,part)).toBe(true);
  vi.stubGlobal("window", {});
  expect(canRemux(media,part)).toBe(false);
});
