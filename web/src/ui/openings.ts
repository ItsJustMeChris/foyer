import { type Channel, openingOf } from "../lists/channels.ts";

// The channel openings, drawn rather than filmed: each is a picture for any moment in time, so
// they're sharp at every size. Mirrors the Mac app's ChannelOpening.swift.

type G = CanvasRenderingContext2D;
interface Stage { g: G; w: number; h: number; x: number; y: number; /** The unit drawings are measured in. */ u: number; reach: number; accent: string; ink: string; text: string; style: Channel["style"] }

const seg = (t: number, a: number, b: number) => Math.min(1, Math.max(0, (t - a) / (b - a)));
const out = (x: number, power = 3) => 1 - (1 - x) ** power;
const inOut = (x: number) => (x < 0.5 ? 4 * x ** 3 : 1 - (-2 * x + 2) ** 3 / 2);
const mix = (a: number, b: number, x: number) => a + (b - a) * x;
/** The same "random" number every frame. */
const rnd = (i: number, salt = 0) => { const v = Math.sin(i * 127.1 + salt * 311.7) * 43758.5453; return v - Math.floor(v); };
const TAU = Math.PI * 2;

const rgb = (hex: string) => { const n = Number.parseInt(hex.slice(1), 16); return [n >> 16, (n >> 8) & 255, n & 255] as const; };
const hex = (c: number[]) => `#${c.map((v) => Math.round(v).toString(16).padStart(2, "0")).join("")}`;
const blend = (a: string, b: string, x: number) => { const p = rgb(a), q = rgb(b); return hex(p.map((v, i) => mix(v, q[i]!, x))); };
const fade = (c: string, a: number) => { const [r, g, b] = rgb(c); return `rgba(${r},${g},${b},${Math.min(1, Math.max(0, a))})`; };
const BLACK = "#000000", WHITE = "#ffffff";

function linear(g: G, x0: number, y0: number, x1: number, y1: number, stops: [number, string][]) { const f = g.createLinearGradient(x0, y0, x1, y1); for (const [at, c] of stops) f.addColorStop(Math.min(1, Math.max(0, at)), c); return f; }
function radial(g: G, x: number, y: number, r: number, stops: [number, string][]) { const f = g.createRadialGradient(x, y, 0, x, y, Math.max(r, 0.01)); for (const [at, c] of stops) f.addColorStop(Math.min(1, Math.max(0, at)), c); return f; }
const fill = (s: Stage, style: string | CanvasGradient) => { s.g.fillStyle = style; s.g.fillRect(0, 0, s.w, s.h); };
const disc = (g: G, x: number, y: number, r: number, style: string | CanvasGradient) => { g.beginPath(); g.arc(x, y, Math.max(0, r), 0, TAU); g.fillStyle = style; g.fill(); };
const layer = (g: G, draw: () => void) => { g.save(); draw(); g.restore(); };

const faces = {
  condensed: { size: 0.225, font: "900 1px 'Sofia Sans Extra Condensed Variable', sans-serif", spacing: 0 },
  wide: { size: 0.115, font: "800 1px 'Hanken Grotesk Variable', sans-serif", spacing: 0.06 },
  rounded: { size: 0.14, font: "700 1px ui-rounded, 'SF Pro Rounded', 'Hanken Grotesk Variable', sans-serif", spacing: -0.01 },
};
function face(s: Stage) { const f = faces[s.style], px = s.u * f.size; s.g.font = f.font.replace("1px", `${px}px`); s.g.letterSpacing = `${px * f.spacing}px`; s.g.textAlign = "center"; s.g.textBaseline = "alphabetic"; return px; }
/** The wordmark's size on this stage, and how far it had to shrink to fit. */
function measure(s: Stage) { const px = face(s), full = s.g.measureText(s.text).width, fit = Math.min(1, (s.w * 0.8) / Math.max(full, 1)); return { width: full * fit, height: px * fit * 1.1, px, fit }; }
/** Capitals sit this far below the middle for the word to look centred. */
const drop = 0.35;
function word(s: Stage, color = WHITE, o: { scale?: number; opacity?: number; blur?: number; dy?: number } = {}) {
  const { scale = 1, opacity = 1, blur = 0, dy = 0 } = o;
  if (opacity <= 0) return;
  layer(s.g, () => {
    const { px, fit } = measure(s);
    s.g.globalAlpha *= opacity;
    if (blur > 0.2) s.g.filter = `blur(${blur}px)`; // Safari ignores this, and the word just fades.
    s.g.translate(s.x, s.y + dy); s.g.scale(fit * scale, fit * scale);
    s.g.fillStyle = color; s.g.fillText(s.text, 0, px * drop);
  });
}
function letters(s: Stage) {
  const px = face(s), all = [...s.text].map((text) => ({ text, width: s.g.measureText(text).width, x: 0 })), total = all.reduce((n, l) => n + l.width, 0);
  let x = -total / 2;
  for (const l of all) { l.x = x + l.width / 2; x += l.width; }
  return { all, px, height: px * 1.1, fit: Math.min(1, (s.w * 0.8) / Math.max(total, 1)) };
}

const drawings: Record<string, (s: Stage, t: number) => void> = {
  glow(s, t) {
    const grow = out(seg(t, 0, 0.7));
    fill(s, radial(s.g, s.x, s.y, s.u * mix(0.1, 0.75, grow), [[0, fade(s.accent, 0.55)], [1, fade(s.accent, 0)]]));
    word(s, WHITE, { scale: mix(0.88, 1, grow) + 0.03 * seg(t, 0.7, 1.8), opacity: seg(t, 0, 0.4), blur: s.u * 0.012 * (1 - grow) });
  },

  /** Velvet curtains part on a lit stage. */
  curtain(s, t) {
    const { g, u } = s, open = inOut(seg(t, 0.3, 1.7));
    fill(s, radial(g, s.x, s.y, u * mix(0.3, 0.7, open), [[0, fade(s.accent, 0.75)], [0.5, fade(s.accent, 0.18)], [1, fade(s.accent, 0)]]));
    word(s, WHITE, { scale: mix(1.1, 1, out(seg(t, 0.3, 2.2))), opacity: seg(t, 0.35, 0.8) });
    const deep = blend(s.accent, BLACK, 0.88), mid = blend(s.accent, BLACK, 0.5), light = blend(s.accent, BLACK, 0.08);
    const shade = linear(g, 0, 0, 0, s.h, [[0, "rgba(0,0,0,.55)"], [0.4, "rgba(0,0,0,.05)"], [1, "rgba(0,0,0,.6)"]]);
    for (const side of [-1, 1]) {
      const far = side < 0 ? s.x : s.w - s.x, inner = far * 1.02 * open, folds = Math.max(6, Math.floor(far / (u * 0.062)));
      // The gathered cloth lags behind at the hem.
      const hem = u * 0.07 * Math.sin(Math.PI * open), edge = s.x + side * inner;
      g.fillStyle = linear(g, edge - side * u * 0.09, 0, edge, 0, [[0, "rgba(0,0,0,0)"], [1, "rgba(0,0,0,.55)"]]);
      g.fillRect(Math.min(edge, edge - side * u * 0.09), 0, u * 0.09, s.h);
      const sway = (k: number) => u * 0.005 * Math.sin(t * 2.4 + k * 1.3);
      for (let i = 0; i < folds; i++) {
        const x0 = s.x + side * (inner + ((far - inner) * i) / folds + sway(i)), x1 = s.x + side * (inner + ((far - inner) * (i + 1)) / folds + sway(i + 1) + 1), drag = (k: number) => -side * hem * (1 - k / folds);
        g.beginPath(); g.moveTo(x0, 0); g.lineTo(x1, 0); g.quadraticCurveTo(x1, s.h * 0.6, x1 + drag(i + 1), s.h); g.lineTo(x0 + drag(i), s.h); g.quadraticCurveTo(x0, s.h * 0.6, x0, 0); g.closePath();
        g.fillStyle = linear(g, x0, 0, x1, 0, [[0, deep], [0.28, mid], [0.46 + 0.08 * rnd(i), light], [0.72, mid], [1, deep]]); g.fill();
        g.fillStyle = shade; g.fill();
      }
    }
  },

  /** Specks of light drift out of a night sky and gather into the name. */
  stardust(s, t) {
    const { g, u } = s;
    fill(s, linear(g, 0, 0, 0, s.h, [[0, s.ink], [1, blend(s.ink, s.accent, 0.35)]]));
    for (let i = 0; i < 110; i++) disc(g, rnd(i, 1) * s.w, rnd(i, 2) ** 1.4 * s.h, u * (0.0006 + 0.0011 * rnd(i, 3)), fade(WHITE, 0.25 + 0.35 * Math.sin(t * (1 + 3 * rnd(i, 4)) + i)));
    const box = measure(s), lit = seg(t, 0.95, 1.5), after = seg(t, 1.35, 2.3);
    layer(g, () => {
      g.globalCompositeOperation = "lighter";
      for (let i = 0; i < 240; i++) {
        const late = rnd(i, 5) * 0.4, p = inOut(seg(t, late, late + 1.05)), swirl = Math.sin(Math.PI * p) * (rnd(i, 10) - 0.5) * u * 0.32;
        const x = mix(rnd(i, 6) * s.w, s.x + (rnd(i, 8) - 0.5) * box.width * 1.02, p) + swirl, y = mix(s.h * (0.35 + 0.8 * rnd(i, 7)), s.y + (rnd(i, 9) - 0.5) * box.height * 0.7, p) - Math.abs(swirl) * 0.5 - after * u * 0.09 * rnd(i, 11);
        const r = u * (0.0009 + 0.0022 * rnd(i, 12) ** 3), a = seg(t, late * 0.5, late * 0.5 + 0.3) * (1 - after) * (0.75 + 0.25 * Math.sin(t * 9 + i));
        if (a <= 0.01) continue;
        disc(g, x, y, r * 5, radial(g, x, y, r * 5, [[0, fade(s.accent, 0.55 * a)], [1, fade(s.accent, 0)]])); disc(g, x, y, r, fade(WHITE, a));
      }
    });
    word(s, s.accent, { scale: 1.01, opacity: lit * (0.9 - 0.4 * seg(t, 1.5, 2.2)), blur: u * 0.022 });
    word(s, WHITE, { opacity: lit });
  },

  /** A camera's iris opens. */
  iris(s, t) {
    const { g, u } = s;
    fill(s, radial(g, s.x, s.y, s.reach * mix(0.55, 1.15, out(seg(t, 0.3, 2))), [[0, blend(s.accent, WHITE, 0.35)], [1 / 3, s.accent], [2 / 3, blend(s.ink, s.accent, 0.4)], [1, s.ink]]));
    word(s, WHITE, { scale: mix(0.72, 1, out(seg(t, 0.3, 1.8))), opacity: seg(t, 0.35, 0.8), blur: u * 0.012 * (1 - out(seg(t, 0.4, 1.3))) });
    const open = inOut(seg(t, 0.35, 1.75)), n = 9;
    if (open >= 1) return;
    const r = u * 0.05 * out(seg(t, 0, 0.3)) * (1 + 0.12 * Math.sin(t * 14) * (1 - seg(t, 0, 0.45))) + s.reach * 1.1 * open, turn = 1.15 * (1 - open) - 0.4, far = s.reach * 3;
    const corner = Array.from({ length: n }, (_, k) => { const a = turn + (k / n) * TAU; return [s.x + r * Math.cos(a), s.y + r * Math.sin(a)] as const; });
    // Along the opening's side, so blades overlap the way real ones do.
    const edge = corner.map(([x, y], k) => { const a = turn + ((k + 0.5) / n) * TAU + Math.PI / 2; return [x + Math.cos(a) * far, y + Math.sin(a) * far] as const; });
    for (let k = 0; k < n; k++) {
      const c = corner[k]!, e = edge[k]!, c2 = corner[(k + 1) % n]!, e2 = edge[(k + 1) % n]!, light = 0.5 + 0.5 * Math.cos(turn + (k / n) * TAU + 0.9);
      g.beginPath(); g.moveTo(...c); g.lineTo(...e); g.lineTo(...e2); g.lineTo(...c2); g.closePath();
      g.fillStyle = linear(g, c[0], c[1], mix(c[0], e2[0], 0.22), mix(c[1], e2[1], 0.22), [[0, blend(s.ink, s.accent, 0.1 + 0.28 * light)], [1, blend(s.ink, BLACK, 0.35)]]); g.fill();
      g.beginPath(); g.moveTo(...c); g.lineTo(...e); g.strokeStyle = fade(blend(s.accent, WHITE, 0.3), 0.25 + 0.35 * light); g.lineWidth = Math.max(0.75, u * 0.0014); g.stroke();
    }
  },

  /** Bands of light run past like water and leave the name behind. */
  current(s, t) {
    const { g, u } = s, rise = out(seg(t, 0, 1.3)), settle = seg(t, 1.1, 2.2);
    fill(s, linear(g, 0, 0, 0, s.h, [[0.2, s.ink], [1, blend(s.ink, s.accent, 0.4)]]));
    layer(g, () => {
      g.globalCompositeOperation = "lighter";
      for (let d = 0; d < 9; d++) {
        const base = s.y + u * (0.2 + 0.03 * d - 0.62 * Math.sin(Math.PI * rise) * (0.5 - d / 16)) + (1 - rise) * s.h * 0.55, swell = u * (0.05 + 0.012 * d) * (1.25 - 0.6 * settle), steps = 60;
        const y = (x: number, lift: number) => base + swell * Math.sin((x / u) * (3.1 + 0.32 * d) - t * (3.4 - 0.18 * d) + d * 0.62 + lift), at = (i: number) => (s.w * i) / steps;
        const hue = d % 3 ? blend(s.accent, s.ink, 0.15 * (d % 3)) : blend(s.accent, WHITE, 0.35), head = Math.min(1, 0.1 + 1.5 * seg(t, 0, 1.2) - 0.35);
        g.beginPath();
        for (let i = 0; i <= steps; i++) g.lineTo(at(i), y(at(i), 0));
        g.strokeStyle = fade(blend(hue, WHITE, 0.4), 0.35 * (1 - 0.5 * settle)); g.lineWidth = Math.max(0.6, u * 0.0013); g.stroke();
        for (let i = steps; i >= 0; i--) g.lineTo(at(i), y(at(i), 0.55) + u * 0.045);
        g.closePath(); g.fillStyle = linear(g, 0, 0, s.w, 0, [[0, fade(hue, 0.05)], [Math.max(0.01, head), fade(hue, 0.38)], [1, fade(hue, 0.1)]]); g.fill();
      }
    });
    // The name is uncovered left to right with a soft edge.
    const box = measure(s), left = s.x - box.width / 2 - u * 0.05, edge = mix(left - u * 0.15, s.x + box.width / 2 + u * 0.2, inOut(seg(t, 0.55, 1.45)));
    word(s, linear(g, (edge - u * 0.12 - s.x) / box.fit, 0, (edge - s.x) / box.fit, 0, [[0, WHITE], [1, "rgba(255,255,255,0)"]]) as unknown as string);
  },

  /** The moon slides across the sun; the name appears in totality. */
  eclipse(s, t) {
    const { g, u } = s, night = blend(s.ink, BLACK, 0.6), slide = inOut(seg(t, 0, 1.1)), grow = out(seg(t, 1.1, 2.3)), box = measure(s);
    const wide = Math.min(Math.max(u * 0.24, box.width * 0.6), s.h * 0.42), r = mix(u * 0.15, wide, grow), total = seg(t, 0.8, 1.15), warm = blend(s.accent, "#FFD9A0", 0.35);
    fill(s, night);
    for (const [reach, strength] of [[2.6, 0.35], [1.7, 0.5], [1.22, 0.9]] as const) { const R = r * reach, rim = 1 / reach; disc(g, s.x, s.y, R, radial(g, s.x, s.y, R, [[0, fade(warm, 0)], [rim * 0.93, fade(warm, 0)], [rim, fade(warm, strength * total * (1 - 0.45 * grow))], [1, fade(warm, 0)]])); }
    layer(g, () => { g.globalAlpha = seg(t, 0, 0.25) * (1 - seg(t, 1, 1.2)); disc(g, s.x, s.y, r * 1.5, radial(g, s.x, s.y, r * 1.5, [[0, fade(warm, 0.5)], [1, fade(warm, 0)]])); disc(g, s.x, s.y, r, WHITE); });
    disc(g, s.x + r * 2.15 * (1 - slide), s.y - r * 0.55 * (1 - slide), r * 1.005, night);
    g.beginPath(); g.arc(s.x, s.y, r, 0, TAU); g.strokeStyle = fade(WHITE, total * (0.85 - 0.6 * grow)); g.lineWidth = Math.max(1, u * 0.0022); g.stroke();
    // The last bead of sunlight
    const bead = Math.sin(Math.PI * seg(t, 0.98, 1.55)), bx = s.x - r * 0.75, by = s.y + r * 0.66;
    if (bead > 0) layer(g, () => {
      g.globalCompositeOperation = "lighter"; g.globalAlpha = bead;
      disc(g, bx, by, u * 0.2, radial(g, bx, by, u * 0.2, [[0, WHITE], [0.5, fade(warm, 0.45)], [1, fade(warm, 0)]]));
      g.beginPath(); g.ellipse(bx, by, u * 0.55, u * 0.0035, 0, 0, TAU); g.fillStyle = radial(g, bx, by, u * 0.55, [[0, fade(WHITE, 0.9)], [1, fade(WHITE, 0)]]); g.fill();
    });
    word(s, WHITE, { scale: mix(0.94, 1, out(seg(t, 1.25, 2.2))) * Math.min(1, (wide * 1.68) / box.width), opacity: seg(t, 1.3, 1.75), blur: u * 0.006 * (1 - seg(t, 1.3, 1.75)) });
  },

  /** Letters drop in one after another and land with a wobble. */
  bounce(s, t) {
    const { g } = s, { all, px, fit } = letters(s);
    disc(g, s.x, s.y, s.reach * 1.05 * out(seg(t, 0, 0.42), 4), s.accent);
    const row = (color: string) => all.forEach((l, i) => {
      const k = t - 0.18 - i * 0.085;
      if (k <= 0) return;
      const y = -s.h * 0.75 * Math.exp(-6.5 * k) * Math.abs(Math.cos(9.5 * k)), press = k > 0.16 ? 0.22 * Math.exp(-7 * (k - 0.16)) * Math.cos(22 * (k - 0.16)) : 0;
      layer(g, () => { face(s); g.translate(s.x + l.x * fit, s.y + y + px * drop * fit); g.scale(fit * (1 + press), fit * (1 - press)); g.fillStyle = color; g.fillText(l.text, 0, 0); });
    });
    row(blend(s.ink, BLACK, 0.3));
    const flip = inOut(seg(t, 1.2, 1.75));
    if (flip > 0) layer(g, () => { g.beginPath(); g.arc(s.x, s.y, s.reach * 1.02 * flip, 0, TAU); g.clip(); fill(s, s.ink); fill(s, radial(g, s.x, s.y, s.u * 0.6, [[0, fade(s.accent, 0.3)], [1, fade(s.accent, 0)]])); row(s.accent); });
  },

  /** The countdown at the head of a film reel, then the title card. */
  leader(s, t) {
    const { g, u } = s, frame = Math.floor(t * 24), beat = 0.44, count = Math.floor(t / beat), counting = count < 3, cream = s.accent, flicker = 0.9 + 0.1 * rnd(frame, 3), m = u * 0.02;
    layer(g, () => {
      g.translate((rnd(frame, 1) - 0.5) * u * 0.0035, (rnd(frame, 2) - 0.5) * u * 0.005);
      const all = (style: string | CanvasGradient) => { g.fillStyle = style; g.fillRect(-m, -m, s.w + 2 * m, s.h + 2 * m); };
      if (counting) {
        const hand = (t / beat - count) * TAU - Math.PI / 2, far = s.reach * 1.2;
        all(blend(cream, BLACK, 0.12 + 0.12 * (1 - flicker)));
        g.beginPath(); g.moveTo(s.x, s.y); g.arc(s.x, s.y, far, -Math.PI / 2, hand); g.closePath(); g.fillStyle = "rgba(0,0,0,.24)"; g.fill();
        g.strokeStyle = "rgba(0,0,0,.78)"; g.lineWidth = Math.max(1, u * 0.0028);
        g.beginPath(); g.moveTo(s.x, s.y); g.lineTo(s.x + Math.cos(hand) * far, s.y + Math.sin(hand) * far); g.moveTo(-m, s.y); g.lineTo(s.w + m, s.y); g.moveTo(s.x, -m); g.lineTo(s.x, s.h + m); g.stroke();
        for (const r of [0.235, 0.205]) { g.beginPath(); g.arc(s.x, s.y, u * r, 0, TAU); g.stroke(); }
        g.font = `800 ${u * 0.3}px 'Hanken Grotesk Variable', sans-serif`; g.textAlign = "center"; g.fillStyle = "rgba(0,0,0,.85)"; g.fillText(String(3 - count), s.x, s.y + u * 0.3 * 0.355);
      } else {
        const k = t - 3 * beat;
        all(radial(g, s.x, s.y, u * 0.75, [[0, blend(s.ink, cream, 0.2)], [1, s.ink]]));
        word(s, cream, { scale: 1 + 0.03 * seg(k, 0, 1.2), opacity: flicker });
        all(fade(cream, 1 - out(seg(k, 0, 0.35))));
      }
    });
    // Dust and scratches, different on every frame
    const dirt = counting ? BLACK : cream;
    for (let i = 0; i < 9; i++) disc(g, rnd(frame * 13 + i, 4) * s.w, rnd(frame * 13 + i, 5) * s.h, u * 0.0022 * rnd(frame + i, 6), fade(dirt, 0.55));
    for (let i = 0; i < 2; i++) if (rnd(Math.floor(frame / 3) + i, 7) > 0.45) { g.fillStyle = fade(dirt, 0.22); g.fillRect(rnd(Math.floor(frame / 5) + i * 7, 8) * s.w, 0, Math.max(0.5, u * 0.0009), s.h); }
    fill(s, radial(g, s.x, s.y, s.reach, [[0, "rgba(0,0,0,0)"], [0.45, "rgba(0,0,0,0)"], [1, "rgba(0,0,0,.55)"]]));
  },

  /** Paint blooms on paper and the name soaks in. */
  watercolour(s, t) {
    const { g, u } = s, paints = [s.accent, blend(s.accent, "#3F8F6B", 0.55), blend(s.accent, WHITE, 0.35), blend(s.accent, "#F2B45A", 0.6)];
    fill(s, "#F5F0E4");
    layer(g, () => {
      g.globalCompositeOperation = "multiply";
      for (let i = 0; i < 11; i++) {
        const late = 0.07 * i, grow = out(seg(t, late, late + 1.5), 4), away = u * 0.075 * Math.sqrt(i), x = s.x + Math.cos(i * 2.4) * away * 1.9, y = s.y + Math.sin(i * 2.4) * away, paint = paints[i % 4]!;
        if (grow <= 0) continue;
        for (let ring = 0; ring < 4; ring++) {
          const r = u * (0.1 + 0.1 * rnd(i, 1)) * grow * (1 - 0.13 * ring), w = i * 5 + ring;
          g.beginPath();
          for (let n = 0; n < 96; n++) { const v = (n / 96) * TAU, e = 1 + 0.1 * Math.sin(3 * v + w) + 0.06 * Math.sin(7 * v + w * 1.7 + t * 0.4) + 0.03 * Math.sin(17 * v + w * 2.3) + 0.018 * Math.sin(31 * v + w); g.lineTo(x + Math.cos(v) * r * e * 1.25, y + Math.sin(v) * r * e); }
          g.closePath(); g.fillStyle = fade(paint, 0.17); g.fill();
          if (!ring) { g.strokeStyle = fade(blend(paint, BLACK, 0.2), 0.22); g.lineWidth = Math.max(0.6, u * 0.0018); g.stroke(); }
        }
      }
    });
    const soak = out(seg(t, 0.75, 1.6));
    word(s, blend(s.ink, s.accent, 0.12), { opacity: soak, blur: u * 0.014 * (1 - soak) });
  },

  /** Every letter spins on its own drum and stops in turn. */
  rolling(s, t) {
    const { g } = s, { all, px, height, fit } = letters(s), pitch = height * 0.92;
    fill(s, radial(g, s.x, s.y, s.u * 0.62, [[0, fade(s.accent, 0.4 + 0.2 * seg(t, 1.3, 1.6))], [1, fade(s.accent, 0)]]));
    layer(g, () => {
      face(s); g.translate(s.x, s.y); g.scale(fit, fit);
      all.forEach((l, i) => {
        if (l.text === " ") return;
        const stop = 0.75 + (0.95 * i) / Math.max(1, all.length - 1), left = (9 + i * 2) * (1 - seg(t, 0, stop)) ** 2.6, drum = /\d/.test(l.text) ? "0123456789" : "ABCDEFGHIJKLMNOPQRSTUVWXYZ";
        layer(g, () => {
          g.beginPath(); g.rect(l.x - l.width * 0.75, -height / 2, l.width * 1.5, height); g.clip();
          for (const step of [Math.floor(left), Math.floor(left) + 1]) {
            const glyph = step ? drum[Math.floor(rnd(i * 31 + step, 2) * drum.length) % drum.length]! : l.text, y = (left - step) * pitch;
            g.globalAlpha = seg(t, 0, 0.2) * Math.max(0, 1 - (Math.abs(y) / pitch) * 1.1); g.fillStyle = left < 0.02 ? WHITE : s.accent; g.fillText(glyph, l.x, y + px * drop);
          }
        });
      });
    });
  },

  /** The name climbs past again and again until one stays. */
  rising(s, t) {
    fill(s, linear(s.g, 0, 0, 0, s.h, [[0.3, s.ink], [1, blend(s.ink, s.accent, 0.45)]]));
    const step = measure(s).height * 0.86, climb = 11 * (1 - seg(t, 0, 1.35)) ** 3, gone = Math.floor(climb), left = 1 - seg(t, 1.05, 1.5), rows = Math.floor(s.h / step / 2) + 2;
    for (let i = -rows; i <= rows + 1; i++) {
      // Rows are numbered by what has gone by, so one particular row ends up in the middle.
      const dy = (i + climb - gone) * step;
      if (i === gone) word(s, WHITE, { scale: 1 + 0.03 * seg(t, 1.3, 1.9), dy }); else word(s, s.accent, { opacity: (0.5 - 0.055 * Math.abs(dy / step)) * left * seg(t, 0, 0.15), dy });
    }
  },
};

/** Seconds before the page starts to show. */
export const lasts = (channel: Channel) => ({ none: 0, glow: 1.3, bounce: 1.9, rising: 1.9, iris: 2.1, rolling: 2.1, leader: 2.3 } as Record<string, number>)[openingOf(channel)] ?? 2.2;

/** Draws one moment of a channel's opening onto a canvas, `w` by `h` in CSS pixels. */
export function drawOpening(g: G, channel: Channel, w: number, h: number, t: number) {
  const s: Stage = { g, w, h, x: w / 2, y: h / 2, u: Math.min(w, h * 1.6), reach: Math.hypot(w, h) / 2, accent: channel.accent, ink: channel.ink, text: channel.wordmark || channel.name || "Channel", style: channel.style };
  fill(s, s.ink);
  layer(g, () => (drawings[openingOf(channel)] ?? drawings.glow!)(s, t));
}
