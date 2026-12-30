// Keep the provider's original station and group names beside these display fields.
// Compatibility normalisation turns raised tags such as ᴴᴰ ⁶⁰ᶠᵖˢ into ordinary text.
// Bound both source and normalised sizes before applying any regular expression.
const normal = (s) => s.slice(0, 256).normalize("NFKC").slice(0, 256).replace(/[\u200B\u200E\u200F\u202A-\u202E\u2066-\u2069\uFEFF]/g, "")
  .replace(/\s+/gu, " ").trim();
export const fold = (s) => s.slice(0, 256).normalize("NFKD").slice(0, 512).toLowerCase().replace(/\p{M}/gu, "").replace(/[^\p{L}\p{N}]+/gu, " ").trim();

// Include joined spellings for "MetroNews" and "60fps" alongside word search.
export function searchable(raw) {
  const words = fold(raw);
  return words.includes(" ") ? words + " " + words.replaceAll(" ", "") : words;
}

const aliases = new Map(Object.entries({
  USA: "US", "UNITED STATES": "US", CAN: "CA", CANADA: "CA", GBR: "UK", "UNITED KINGDOM": "UK",
  MEXICO: "MX", BRASIL: "BR", BRAZIL: "BR", TURKIYE: "TR", TURKEY: "TR", ESPANA: "ES", SPAIN: "ES",
  FRANCE: "FR", DEUTSCHLAND: "DE", GERMANY: "DE", ITALIA: "IT", 日本: "JP", مصر: "EG",
}));
const regions = new Intl.DisplayNames("en", { type: "region", fallback: "none" });
const codes = new Set();
function isRegion(tag) {
  if (codes.has(tag)) return true;
  if (!/^[A-Z]{2}$/.test(tag) || tag === "TV" || !regions.of(tag)) return false;
  codes.add(tag);
  return true;
}
const prefix = /^([^:|]{1,24}?) *(?:[:|]+| [-–—]) *(.+)$/u;
const badge = /(?:^|[ |:·-])[\[(]?(HD(?: *\/ *RAW)?|FHD|UHD|SD|[48]K|RAW|VIP|HDR(?:10)?|HEVC|H\.26[45]|(?:480|576|720|1080|2160|3840)[PI]|\d{2,3}(?:\.\d+)? *FPS)[\])]?$/i;
const market = / +\[([\p{L}\p{M} .'’-]+,? [a-z]{2})\]$/iu;

// Only remove unmistakable separators. Stars, hashtags and repeated names can
// belong to real stations. Never use a display name as a stream identifier.
function divider(s) {
  return /^(?:#{4,}|={5,}|[─━]{4,})/u.test(s) && /(?:#{4,}|={5,}|[─━]{4,})$/u.test(s);
}

export function display(raw, station = false) {
  let value = normal(raw), region, location, primary;
  const lead = prefix.exec(value);
  if (lead) {
    const tag = lead[1].trim().toUpperCase();
    if (/^(?:[48]K|UHD|FHD|HD|SD)$/.test(tag)) primary = tag;
    else if (isRegion(tag)) region = tag;
    else region = aliases.get(fold(tag).toUpperCase());
    if (region || primary) value = lead[2].trim();
  }
  if (station && divider(value)) return null;
  const fallback = value;
  value = value.replace(/^[☼★☆✦• ]+|[☼★☆✦• ]+$/gu, "");
  const tags = [];
  // Strip only trailing descriptors and never consume a whole station name.
  for (let n = 0; value && n < 8; n++) {
    const city = station && !location && market.exec(value);
    if (city) {
      location = city[1];
      value = value.slice(0, city.index).trim();
      continue;
    }
    const hit = badge.exec(value);
    if (!hit || !hit.index) break;
    const tag = hit[1].replaceAll(" ", "").toUpperCase().replace(/FPS$/, "fps");
    if (!tags.includes(tag)) tags.unshift(tag);
    value = value.slice(0, hit.index).replace(/[ |:·-]+$/, "");
  }
  // Some feeds separate the trailing badge with a full stop ("NEWS. UHD").
  // Preserve dotted initials like "W.N.E.T." and punctuation inside the name.
  if (tags.length) value = value.replace(/(\p{L}{2})\.$/u, "$1");
  const quality = primary || tags.join(" ") || undefined;
  return { label: value || fallback || raw.slice(0, 256), region, quality, location };
}
