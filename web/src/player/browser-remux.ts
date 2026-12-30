import {
  canEncodeAudio, Conversion, EncodedPacketSink, EncodedVideoPacketSource, Input, MATROSKA, MP4,
  Mp4OutputFormat, Output, StreamTarget, UrlSource, WEBM,
  type ConversionAudioOptions, type InputAudioTrack, type StreamTargetChunk,
} from "mediabunny";

export interface RemuxInfo { mime: string; duration: number; offset: number; audio: string }
interface Destination {
  init: (info: RemuxInfo) => Promise<void>;
  append: (bytes: Uint8Array<ArrayBuffer>) => Promise<void>;
}

function supports(video: string, audio?: string) {
  const mse = window.MediaSource ?? (window as unknown as { ManagedMediaSource?: typeof MediaSource }).ManagedMediaSource;
  return mse?.isTypeSupported('video/mp4; codecs="' + [video, audio].filter(Boolean).join(", ") + '"');
}

// Check the selected audio track separately. Only bring in the WASM decoder
// for a format the browser cannot play in the original bitstream.
async function sound(track: InputAudioTrack, video: string) {
  const codec = await track.getCodec();
  if (!codec) throw new Error("Unknown audio codec.");
  const original = await track.getCodecParameterString();
  const label = codec === "truehd" ? "TrueHD" : codec.toUpperCase();
  if (original && supports(video, original)) {
    return { options: {} as ConversionAudioOptions, description: label + " · direct", copy: true };
  }
  switch (codec) {
    case "truehd": (await import("@mediabunny/truehd")).registerTrueHdDecoder(); break;
    case "dts": (await import("@mediabunny/dts")).registerDtsDecoder(); break;
    case "ac3":
    case "eac3": (await import("@mediabunny/ac3")).registerAc3Decoder(); break;
  }
  const channels = await track.getNumberOfChannels();
  for (const numberOfChannels of new Set([channels, Math.min(2, channels)])) {
    for (const target of ["aac", "opus"] as const) {
      if (!supports(video, target === "aac" ? "mp4a.40.2" : "opus")) continue;
      const options = { codec: target, numberOfChannels, sampleRate: 48000, bitrate: numberOfChannels > 2 ? 384000 : 192000, forceTranscode: true };
      if (await canEncodeAudio(target, options)) {
        return { options, description: label + " → " + target.toUpperCase() + " · " + numberOfChannels + " ch", copy: false };
      }
    }
  }
  throw new Error("This browser cannot encode a compatible audio track.");
}

/** Open a new range reader on seek. offset restores the original timeline
 * in MSE, including the preceding video keyframe needed to decode start. */
export async function remux(url: string, start: number, audioIndex: number, signal: AbortSignal, output: Destination): Promise<void> {
  signal.throwIfAborted();
  const input = new Input({
    formats: [MATROSKA, WEBM, MP4],
    source: new UrlSource(url, {
      maxCacheSize: 16 << 20, parallelism: 2,
      getRetryDelay: attempt => attempt < 2 ? 0.25 * (attempt + 1) : null,
      handleUnhandledError: () => {}, // A pending reader still receives the error.
    }),
  });
  let job: Conversion | undefined;
  const stop = () => {
    if (job && job.state !== "done" && job.state !== "canceled") void job.cancel().catch(() => {});
    input.dispose();
  };
  signal.addEventListener("abort", stop, { once: true });
  try {
    const [video, tracks] = await Promise.all([input.getPrimaryVideoTrack(), input.getAudioTracks()]);
    if (!video) throw new Error("No video track.");
    const audio = tracks[audioIndex] ?? tracks[0];
    const videoCodec = await video.getCodecParameterString();
    if (!videoCodec || !supports(videoCodec)) throw new Error("The browser cannot play this video codec directly.");
    // Keep the same timeline when switching between differently delayed tracks.
    const selected = [video, ...tracks];
    const origin = Math.max(0, await input.getFirstTimestamp(selected));
    const end = await input.getDurationFromMetadata(selected) ?? await input.computeDuration(selected);
    const duration = end - origin;
    const sink = new EncodedPacketSink(video);
    const key = await sink.getKeyPacket(origin + Math.max(0, start), { verifyKeyPackets: true })
      ?? await sink.getFirstKeyPacket({ verifyKeyPackets: true });
    if (!key) throw new Error("No video keyframe.");
    const trim = start > 0 ? Math.max(origin, key.timestamp) : origin;
    const soundPlan = audio && await sound(audio, videoCodec);
    signal.throwIfAborted();

    let expected = 0;
    let initial = true;
    let header: Uint8Array<ArrayBuffer> | undefined;
    // The muxer flushes ftyp before any track is known. Hold this one small
    // header so asking for the exact MIME type cannot stall the first packet.
    const writable = new WritableStream<StreamTargetChunk>({
      async write({ position, data }) {
        signal.throwIfAborted();
        if (position !== expected) throw new Error("Non-sequential MP4 output.");
        expected += data.byteLength;
        if (!position && data.byteLength < 1024) { header = data.slice(); return; }
        if (initial) {
          initial = false;
          const mime = await mux.getMimeType();
          signal.throwIfAborted();
          await output.init({ mime, duration, offset: trim - origin, audio: soundPlan?.description ?? "No audio" });
          if (header) await output.append(header);
          header = undefined;
        }
        signal.throwIfAborted();
        await output.append(data);
      },
    }, { highWaterMark: 1 });
    const mux = new Output({
      format: new Mp4OutputFormat({ fastStart: "fragmented", minimumFragmentDuration: 1 }),
      target: new StreamTarget(writable),
    });
    job = await Conversion.init({
      input, output: mux, tags: {}, showWarnings: false,
      trim: { start: trim },
      copy: { mode: soundPlan && !soundPlan.copy ? "preferred" : "forced", boundaryPolicy: "expand", shiftTolerance: 0 },
      video: track => ({ discard: track !== video }),
      audio: track => track === audio ? soundPlan?.options : { discard: true },
    });
    signal.throwIfAborted();
    // The copy mode is global. When audio requires conversion, reject a
    // video encoder before execute() can start it.
    if (!job.isValid || !job.utilizedTracks.includes(video) || !mux.tracks.some(t => t.source instanceof EncodedVideoPacketSource))
      throw new Error("Cannot copy this video stream into MP4.");
    if (audio && !job.utilizedTracks.includes(audio)) throw new Error("Cannot decode this audio stream in the browser.");
    await job.execute();
    if (initial) throw new Error("No playable MP4 fragments were generated.");
  } catch (error) {
    signal.throwIfAborted();
    // Network exceptions from the reader may contain a signed source URL.
    if (error instanceof Error && (error.message.includes(url) || /https?:\/\//i.test(error.message)))
      throw new Error("Unable to read the requested media range.");
    throw error;
  } finally {
    signal.removeEventListener("abort", stop);
    stop();
  }
}
