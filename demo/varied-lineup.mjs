// Synthetic fixtures for provider naming conventions, not a copy of a real playlist.
const areas = "US CA GB FR DE MX ES IT BR AU NZ PT NL IN IE ZA AE PL AT JP SE NO GR CH".split(" ");
const genres = ["Sports", "Cinema", "Documentary", "Family", "Regional", "News", "Entertainment", "Culture", "Events", "Music"];
const cities = ["Albany NY", "Richmond VA", "Monterey CA", "Portland OR", "Phoenix AZ", "Austin TX", "Boston MA", "Madison WI", "Memphis TN", "Reno NV", "Denver CO", "Tucson AZ"];
const networks = ["Metro", "Arc", "Tempo", "Peak", "Globe", "Atlas", "Pulse", "Spectrum", "Current", "Pico"];
const quality = ["ᴴᴰ/ᴿᴬᵂ ⁶⁰ᶠᵖˢ", "ⱽᴵᴾ", "ᵁᴴᴰ ³⁸⁴⁰ᴾ", "PPV", "ᴴᴰ"];
export function variedGroup(i) {
  if (!i) return "US| METRO ᴴᴰ/ᴿᴬᵂ ⁶⁰ᶠᵖˢ";
  const area = areas[i % areas.length], genre = Math.floor(i / areas.length), label = genres[genre % genres.length];
  return area + "| " + label.toUpperCase() + " " + quality[Math.floor(genre / genres.length)];
}
export function variedStation(id, group) {
  if (id === 1) return "##### METRO ᴴᴰ/ᴿᴬᵂ ⁶⁰ᶠᵖˢ #####";
  const area = group.split("|")[0];
  const special = ["METRO NEWS. UHD", "METRO NEWS HD", "METRO NEWS HD", "METRO WEATHER HD", "METRO SPORTS 1 4K", "METRO SPORTS 1 HD", "METRO SPORTS 2 HD", "METRO SPORTS 2 SD", "METRO NEWS WEST"];
  if (id < 11) return area + ": " + special[id - 2];
  const city = cities[(id - 11) % cities.length].toUpperCase();
  const network = id <= 293 ? "Metro" : networks[id % networks.length];
  return area + ": " + network.toUpperCase() + " NET [" + city + "] " + ["FHD","HD","4K"][Math.floor(id / 12) % 3];
}
