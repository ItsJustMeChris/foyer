// Run with node demo/make-browser-fixtures.mjs from the repo root. Requires FFmpeg and ffprobe.
// CLIPS="$PWD/demo/.cache/browser" DEMO_NO_TRANSCODE=1 node demo/server.mjs
// Pick the file with /demo/clip?eac3.mkv,960,540 before opening a movie.
import { execFileSync } from "node:child_process";
import { mkdirSync } from "node:fs";
import { fileURLToPath } from "node:url";
import assert from "node:assert/strict";

const cwd = fileURLToPath(new URL(".cache/browser/", import.meta.url));
mkdirSync(cwd, { recursive: true });
const seconds = 20;
const picture = ["-f", "lavfi", "-i", `testsrc2=size=960x540:rate=24:duration=${seconds}`];
const encode = ["-c:v", "libx264", "-preset", "veryfast", "-crf", "27", "-pix_fmt", "yuv420p",
  "-g", "24", "-keyint_min", "24", "-sc_threshold", "0"];
const variants = [
  ["aac", "aac", "stereo", "128k"],
  ["eac3", "eac3", "5.1(side)", "384k"],
  ["dts", "dca", "5.1(side)", "768k"],
  ["truehd", "truehd", "5.1(side)", null],
];

for (const [codec, encoder, layout, bitrate] of variants) {
  // Low-level calibration tones, with a dedicated 60 Hz LFE channel.
  const frequencies = layout === "stereo" ? [440, 441] : [440, 441, 442, 60, 443, 444];
  const tones = frequencies.map(hz => `0.025*sin(2*PI*${hz}*t)`).join("|");
  const file = codec + ".mkv";
  const first = codec === "aac";
  // Reuse the same H.264 bitstream so only the audio format changes.
  execFileSync("ffmpeg", ["-hide_banner", "-loglevel", "error", "-nostdin", "-y",
    ...(first ? picture : ["-i", "aac.mkv"]),
    "-f", "lavfi", "-i", `aevalsrc=${tones}:s=48000:d=${seconds}:c=${layout}`,
    "-map", "0:v:0", "-map", "1:a:0", ...(first ? encode : ["-c:v", "copy"]),
    "-c:a", encoder, "-strict", "experimental", ...(bitrate ? ["-b:a", bitrate] : []),
    "-metadata:s:a:0", "language=eng", "-t", String(seconds), file], { cwd, stdio: "inherit" });

  const probe = JSON.parse(execFileSync("ffprobe", ["-v", "error", "-show_streams", "-show_format", "-of", "json", file], { cwd }));
  const [video, audio] = probe.streams;
  assert.equal(probe.streams.length, 2);
  assert.deepEqual([video.codec_name, video.width, video.height, video.pix_fmt, video.avg_frame_rate],
    ["h264", 960, 540, "yuv420p", "24/1"]);
  assert.deepEqual([audio.codec_name, audio.channels, audio.sample_rate], [codec, frequencies.length, "48000"]);
  assert.ok(Math.abs(Number(probe.format.duration) - seconds) < 0.1);
  console.log(file, video.codec_name, video.pix_fmt, audio.codec_name, audio.channel_layout,
    audio.sample_rate + " Hz", probe.format.duration + " s", probe.format.size + " B");
}
