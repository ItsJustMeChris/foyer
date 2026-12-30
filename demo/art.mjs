// Generated posters and backdrops: abstract compositions seeded by title.
import sharp from "sharp";

export const hash = (s) => { let h = 2166136261; for (const c of s) h = Math.imul(h ^ c.charCodeAt(0), 16777619); return h >>> 0; };
const rng = (seed) => () => { seed = (seed + 0x6d2b79f5) | 0; let t = Math.imul(seed ^ (seed >>> 15), 1 | seed); t = (t + Math.imul(t ^ (t >>> 7), 61 | t)) ^ t; return ((t ^ (t >>> 14)) >>> 0) / 4294967296; };
export const palettes = [
  ["#0e1a2b", "#1f4e6b", "#e2874a", "#f6d9a8"], ["#1c0f1f", "#5a1f3d", "#d1495b", "#f2c6a0"], ["#0c1f1a", "#1f5a49", "#8fbf7f", "#efe7c4"],
  ["#15131f", "#3c3470", "#8c7ae6", "#e9e2ff"], ["#1d120b", "#6b3a1a", "#e09f3e", "#fbeccb"], ["#0b1524", "#23486e", "#7fb7d6", "#eef5f7"],
  ["#1a0b0b", "#7a1a16", "#e4572e", "#f7d6bf"], ["#101510", "#3a4a2f", "#b5b867", "#f3eed3"], ["#0a1418", "#0f4c5c", "#fb8b24", "#ffe1b8"], ["#170f22", "#472a63", "#e36588", "#fbd1d9"],
];
export const paletteFor = (title) => palettes[hash(title) % palettes.length];
const esc = (s) => s.replace(/&/g, "&amp;").replace(/</g, "&lt;");

function scene(w, h, title) {
  const r = rng(hash(title)), [a, b, c, d] = paletteFor(title), kind = hash(title + "k") % 5, out = [];
  out.push(`<defs><linearGradient id="g" x1="0" y1="0" x2="${r() > 0.5 ? 0.4 : 0}" y2="1"><stop offset="0" stop-color="${a}"/><stop offset=".62" stop-color="${b}"/><stop offset="1" stop-color="${c}"/></linearGradient>
  <filter id="n"><feTurbulence type="fractalNoise" baseFrequency=".8" numOctaves="2" seed="${hash(title) % 99}"/><feColorMatrix values="0 0 0 0 1 0 0 0 0 1 0 0 0 0 1 0 0 0 .1 0"/></filter></defs><rect width="${w}" height="${h}" fill="url(#g)"/>`);
  const m = Math.min(w, h);
  if (kind === 0) {
    const x = w * (0.3 + r() * 0.4), y = h * (0.3 + r() * 0.15), R = m * (0.17 + r() * 0.1);
    out.push(`<circle cx="${x}" cy="${y}" r="${R}" fill="${d}"/>`);
    for (let i = 0; i < 4; i++) { const base = h * (0.52 + i * 0.12); let p = `M0 ${h} L0 ${base}`; for (let s = 0; s <= 8; s++) p += ` L${(w * s) / 8} ${base - r() * h * 0.13}`; out.push(`<path d="${p} L${w} ${h}Z" fill="${i % 2 ? a : b}" opacity="${0.55 + i * 0.15}"/>`); }
  } else if (kind === 1) {
    for (let i = 9; i > 0; i--) out.push(`<circle cx="${w * 0.5}" cy="${h * 0.42}" r="${m * 0.075 * i}" fill="${[a, b, c, d][i % 4]}" opacity=".85"/>`);
  } else if (kind === 2) {
    for (let i = 0; i < 9; i++) out.push(`<rect x="${-w * 0.5}" y="${(h / 9) * i * 1.3 - h * 0.2}" width="${w * 2}" height="${h * (0.02 + r() * 0.08)}" fill="${[b, c, d, a][i % 4]}" transform="rotate(${-24 + r() * 6} ${w / 2} ${h / 2})" opacity=".9"/>`);
  } else if (kind === 3) {
    for (let i = 0; i < 16; i++) { const bw = w * (0.04 + r() * 0.08), bh = h * (0.15 + r() * 0.45), x = r() * w; out.push(`<rect x="${x}" y="${h - bh}" width="${bw}" height="${bh}" fill="${r() > 0.5 ? a : b}"/>`); if (r() > 0.35) out.push(`<rect x="${x + bw * 0.3}" y="${h - bh * 0.8}" width="${bw * 0.2}" height="${bw * 0.3}" fill="${d}"/>`); }
    out.push(`<circle cx="${w * 0.72}" cy="${h * 0.2}" r="${m * 0.07}" fill="${d}"/>`);
  } else {
    for (let i = 0; i < 6; i++) out.push(`<ellipse cx="${w * r()}" cy="${h * r()}" rx="${m * (0.15 + r() * 0.35)}" ry="${m * (0.1 + r() * 0.3)}" fill="${[b, c, d][i % 3]}" opacity=".5" transform="rotate(${r() * 90} ${w / 2} ${h / 2})"/>`);
  }
  out.push(`<rect width="${w}" height="${h}" filter="url(#n)"/>`);
  return out.join("");
}

function wrap(title, max) { const lines = [""]; for (const word of title.split(" ")) { if ((lines.at(-1) + " " + word).trim().length > max && lines.at(-1)) lines.push(word); else lines[lines.length - 1] = (lines.at(-1) + " " + word).trim(); } return lines.slice(0, 5); }

export async function poster(title, w, h) {
  const lines = wrap(title.toUpperCase(), 13), size = Math.min(92, 1000 / Math.max(...lines.map((l) => l.length), 8)), d = paletteFor(title)[3];
  const text = lines.map((l, i) => `<text x="44" y="${856 - (lines.length - 1 - i) * size * 0.95}" font-family="Avenir Next Condensed, Arial Narrow, sans-serif" font-weight="800" font-size="${size}" fill="${d}">${esc(l)}</text>`).join("");
  return sharp(Buffer.from(`<svg xmlns="http://www.w3.org/2000/svg" viewBox="0 0 600 900" width="600" height="900">${scene(600, 900, title)}<defs><linearGradient id="s" x1="0" y1="0" x2="0" y2="1"><stop offset=".5" stop-color="#000" stop-opacity="0"/><stop offset="1" stop-color="#000" stop-opacity=".72"/></linearGradient></defs><rect width="600" height="900" fill="url(#s)"/>${text}</svg>`)).resize(w, h, { fit: "cover" }).jpeg({ quality: 84 }).toBuffer();
}
export const backdrop = (title, w, h) => sharp(Buffer.from(`<svg xmlns="http://www.w3.org/2000/svg" viewBox="0 0 1920 1080" width="1920" height="1080">${scene(1920, 1080, title)}</svg>`)).resize(w, h, { fit: "cover" }).jpeg({ quality: 84 }).toBuffer();
export function logo(title, w, h) {
  const lines = wrap(title, 16), size = 120;
  const text = lines.map((l, i) => `<text x="10" y="${size * (i + 0.9)}" font-family="Didot, Georgia, serif" font-weight="700" font-size="${size}" fill="#fff">${esc(l)}</text>`).join("");
  const W = Math.max(...lines.map((l) => l.length)) * size * 0.62 + 20, H = lines.length * size * 1.08;
  return sharp(Buffer.from(`<svg xmlns="http://www.w3.org/2000/svg" viewBox="0 0 ${W} ${H}" width="${W}" height="${H}">${text}</svg>`)).resize(w, h, { fit: "inside" }).png().toBuffer();
}
