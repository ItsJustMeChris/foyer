import { describe, expect, it } from "vitest";
import { display, fold } from "./labels.mjs";

describe("Provider labels", () => {
  it("separates region, group title and technical badges", () => {
    expect(display("US| Metro ᴴᴰ/ᴿᴬᵂ ⁶⁰ᶠᵖˢ")).toMatchObject({ region: "US", label: "Metro", quality: "HD/RAW 60fps" });
    expect(display("CA| SPORTS PPV ⱽᴵᴾ")).toMatchObject({ region: "CA", label: "SPORTS PPV", quality: "VIP" });
    expect(display("4K| RELAX ᵁᴴᴰ ³⁸⁴⁰ᴾ ☼")).toMatchObject({ region: undefined, label: "RELAX", quality: "4K" });
    expect(display("México | Deportes")).toMatchObject({ region: "MX", label: "Deportes" });
    expect(display("日本 | スポーツ")).toMatchObject({ region: "JP", label: "スポーツ" });
  });

  it("extracts markets and quality from the end while retaining the station's identity", () => {
    expect(display("US: METRO NET [DETROIT MI]", true)).toMatchObject({ region: "US", label: "METRO NET", location: "DETROIT MI" });
    expect(display("ＵＳ： ＭＥＴＲＯ   ＮＥＷＳ [ST. LOUIS MO] [HD]", true))
      .toMatchObject({ region: "US", label: "METRO NEWS", location: "ST. LOUIS MO", quality: "HD" });
    expect(display("CA: Sports 4K [Montréal QC]", true)).toMatchObject({ label: "Sports", location: "Montréal QC", quality: "4K" });
    expect(display("US: METRO NEWS. UHD", true)).toMatchObject({ label: "METRO NEWS", quality: "UHD" });
    expect(display("W.N.E.T. HD", true)).toMatchObject({ label: "W.N.E.T.", quality: "HD" });
    for (const title of ["HD", "#1 Hits", "Music 24/7", "TV: HD Radio", "Station [East]", "Cinéma+"]) {
      expect(display(title, true).label).toBe(title);
    }
  });

  it("recognises clear dividers without dropping a real hashtagged station", () => {
    for (const title of ["##### METRO ᴴᴰ/ᴿᴬᵂ ⁶⁰ᶠᵖˢ #####", "＃＃＃＃＃", "US| ===== CHANNELS =====", "──────"]) {
      expect(display(title, true)).toBeNull();
    }
    expect(display("# News #", true).label).toBe("# News #");
  });

  it("bounds compatibility expansion and ignores punctuation and accents in searches", () => {
    const long = "ﷺ".repeat(10_000);
    expect(display(long).label.length).toBeLessThanOrEqual(256);
    expect(fold(long).length).toBeLessThanOrEqual(512);
    expect(fold("CA: MÉTRO/ＮＥＷＳ [Montréal QC]")).toBe("ca metro news montreal qc");
  });
});
