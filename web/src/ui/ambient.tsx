import { useEffect } from "react";
import type { Colors } from "../plex/types.ts";

// Plex samples four corner colours from every backdrop. Painting with them ties each screen
// to its artwork without analysing any images here. CSS animates between them.
const corners = [["--tl", "topLeft"], ["--tr", "topRight"], ["--br", "bottomRight"], ["--bl", "bottomLeft"]] as const;
export function useAmbient(colors?: Colors) {
  useEffect(() => {
    const root = document.documentElement.style;
    for (const [name, corner] of corners) { const hex = colors?.[corner]; hex && /^#?[0-9a-f]{6}$/i.test(hex) ? root.setProperty(name, `#${hex.replace("#", "")}`) : root.removeProperty(name); }
  }, [colors]);
}
