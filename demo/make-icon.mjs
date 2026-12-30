// Draws the app icon: an open door letting light into a dark lobby.
import { mkdir, writeFile } from "node:fs/promises";
import sharp from "sharp";

const svg = (pad) => { const s = 1024 - pad * 2, r = s * 0.225, k = s / 824; const at = (x, y) => `${pad + x * k} ${pad + y * k}`; return `<svg xmlns="http://www.w3.org/2000/svg" width="1024" height="1024">
<defs><linearGradient id="w" x1="0" y1="0" x2="0" y2="1"><stop offset="0" stop-color="#4a1319"/><stop offset="1" stop-color="#16070a"/></linearGradient>
<linearGradient id="l" x1="0" y1="0" x2="0" y2="1"><stop offset="0" stop-color="#fff6e2"/><stop offset="1" stop-color="#ffcf8a"/></linearGradient>
<linearGradient id="f" x1="0" y1="0" x2="0" y2="1"><stop offset="0" stop-color="#ffd79b" stop-opacity=".95"/><stop offset="1" stop-color="#ff9e57" stop-opacity=".12"/></linearGradient>
<linearGradient id="d" x1="0" y1="0" x2="1" y2="0"><stop offset="0" stop-color="#7a222b"/><stop offset="1" stop-color="#3a0f15"/></linearGradient>
<clipPath id="c"><rect x="${pad}" y="${pad}" width="${s}" height="${s}" rx="${r}"/></clipPath></defs>
<g clip-path="url(#c)"><rect x="${pad}" y="${pad}" width="${s}" height="${s}" fill="url(#w)"/>
<path d="M${at(322, 560)} L${at(502, 560)} L${at(720, 824)} L${at(104, 824)}Z" fill="url(#f)"/>
<path d="M${at(322, 178)} L${at(502, 178)} L${at(502, 560)} L${at(322, 560)}Z" fill="url(#l)"/>
<path d="M${at(502, 178)} L${at(632, 128)} L${at(632, 640)} L${at(502, 560)}Z" fill="url(#d)"/>
<circle cx="${pad + 606 * k}" cy="${pad + 392 * k}" r="${11 * k}" fill="#ffd79b"/></g></svg>`; };
const mac = new URL("../mac/App/Assets.xcassets/AppIcon.appiconset/", import.meta.url).pathname, web = new URL("../web/public/", import.meta.url).pathname;
await mkdir(web, { recursive: true });
const images = [];
for (const size of [16, 32, 128, 256, 512]) for (const scale of [1, 2]) {
  const filename = `icon-${size}@${scale}x.png`;
  await sharp(Buffer.from(svg(100))).resize(size * scale).png().toFile(mac + filename);
  images.push({ idiom: "mac", size: `${size}x${size}`, scale: `${scale}x`, filename });
}
await writeFile(mac + "Contents.json", JSON.stringify({ images, info: { author: "xcode", version: 1 } }, null, 2));
for (const size of [192, 512]) await sharp(Buffer.from(svg(0))).resize(size).png().toFile(`${web}icon-${size}.png`);
