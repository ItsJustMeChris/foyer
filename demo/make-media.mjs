// Renders the clips the demo server plays. MKV: two audio tracks, two subtitle tracks and
// chapters. MP4: browser-friendly. HLS: stands in for a server-side conversion.
import { execFileSync } from "node:child_process";
import { existsSync, mkdirSync, rmSync, writeFileSync } from "node:fs";

const dir = new URL(".cache/media/", import.meta.url).pathname;
mkdirSync(dir + "hls", { recursive: true });
const ff = (...args) => execFileSync("ffmpeg", ["-hide_banner", "-loglevel", "error", "-y", ...args], { stdio: "inherit" });
const secs = 180;
const stamp = (s) => new Date(s * 1000).toISOString().slice(11, 23).replace(".", ",");
const srt = (lang) => Array.from({ length: secs / 5 }, (_, i) =>
  `${i + 1}\n${stamp(i * 5 + 0.5)} --> ${stamp(i * 5 + 4.5)}\n${lang === "en" ? `This is subtitle line ${i + 1}.` : `Esta es la línea ${i + 1}.`}\n`).join("\n");
writeFileSync(dir + "en.srt", srt("en"));
writeFileSync(dir + "es.srt", srt("es"));
writeFileSync(dir + "chapters.txt", ";FFMETADATA1\n" + [0, 45, 90, 150].map((s, i, a) =>
  `[CHAPTER]\nTIMEBASE=1/1\nSTART=${s}\nEND=${a[i + 1] ?? secs}\ntitle=${["Opening", "The middle", "The turn", "Credits"][i]}\n`).join(""));

if (!existsSync(dir + "sample.mp4")) {
  ff("-f", "lavfi", "-i", `gradients=s=1280x720:r=24:d=${secs}:speed=0.012:c0=0x1b2a49:c1=0xc2543f:c2=0xe8b56a:c3=0x2c1a3d:nb_colors=4:type=radial`,
    "-f", "lavfi", "-i", `sine=frequency=196:duration=${secs}`, "-filter:a", "volume=0.05,tremolo=f=0.5:d=0.6",
    "-c:v", "libx264", "-preset", "veryfast", "-crf", "24", "-g", "48", "-pix_fmt", "yuv420p", "-c:a", "aac", "-ac", "2", "-movflags", "+faststart", dir + "sample.mp4");
}
if (!existsSync(dir + "sample.mkv")) {
  ff("-i", dir + "sample.mp4", "-f", "lavfi", "-i", `sine=frequency=294:duration=${secs}`, "-i", dir + "en.srt", "-i", dir + "es.srt", "-i", dir + "chapters.txt",
    "-map", "0:v", "-map", "0:a", "-map", "1:a", "-map", "2", "-map", "3", "-map_metadata", "4", "-c:v", "copy", "-c:a:0", "copy", "-c:a:1", "ac3", "-filter:a:1", "volume=0.05",
    "-c:s", "srt", "-metadata:s:a:0", "language=eng", "-metadata:s:a:0", "title=Stereo", "-metadata:s:a:1", "language=spa", "-metadata:s:a:1", "title=Doblaje",
    "-metadata:s:s:0", "language=eng", "-metadata:s:s:1", "language=spa", dir + "sample.mkv");
}
if (!existsSync(dir + "hls/index.m3u8")) {
  ff("-i", dir + "sample.mp4", "-c", "copy", "-f", "hls", "-hls_time", "6", "-hls_playlist_type", "vod", "-hls_segment_filename", dir + "hls/%03d.ts", dir + "hls/index.m3u8");
}
if (!existsSync(dir + "thumb-000.jpg")) ff("-i", dir + "sample.mp4", "-vf", "fps=1/10,scale=320:-2", dir + "thumb-%03d.jpg");
if (!existsSync(dir + "sample-hdr.mkv")) {
  // An HDR test card, one frame held for a minute: greys of 10, 100, 203, 600 and 1000 nits above a ramp from black to 1000.
  const W = 960, H = 400, pq = (nits) => { const y = (nits / 10000) ** 0.1593017578125; return ((0.8359375 + 18.8515625 * y) / (1 + 18.6875 * y)) ** 78.84375; }, code = (v) => Math.round(64 + 876 * v);
  const card = new Uint16Array(W * H * 1.5).fill(512), greys = [10, 100, 203, 600, 1000].map((n) => code(pq(n)));
  for (let y = 0; y < H; y++) for (let x = 0; x < W; x++) card[y * W + x] = y < H / 2 ? greys[Math.floor((x * 5) / W)] : code((pq(1000) * x) / (W - 1));
  writeFileSync(dir + "card.yuv", card);
  ff("-stream_loop", "-1", "-f", "rawvideo", "-pix_fmt", "yuv420p10le", "-s", `${W}x${H}`, "-r", "24", "-i", dir + "card.yuv", "-i", dir + "sample.mp4", "-map", "0:v", "-map", "1:a", "-t", "60", "-c:a", "copy",
    "-c:v", "libx265", "-preset", "fast", "-crf", "16", "-vf", "setparams=color_primaries=bt2020:color_trc=smpte2084:colorspace=bt2020nc:range=tv",
    "-x265-params", "log-level=error:hdr10=1:repeat-headers=1:colorprim=bt2020:transfer=smpte2084:colormatrix=bt2020nc:range=limited:master-display=G(13250,34500)B(7500,3000)R(34000,16000)WP(15635,16450)L(10000000,50):max-cll=1000,200",
    dir + "sample-hdr.mkv");
  rmSync(dir + "card.yuv");
}
console.log("media ready");
