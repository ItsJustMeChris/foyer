import react from "@vitejs/plugin-react";
import { defineConfig, type Plugin } from "vite";
// @ts-expect-error plain JS module shared with the production server
import { listHandler } from "./server/lists.mjs";

// @ts-expect-error plain JS module shared with the production server
import { kinoHandler } from "./server/kino.mjs";
// @ts-expect-error plain JS module shared with the production server
import { iptvHandler } from "./server/iptv.mjs";

const lists: Plugin = {
  name: "foyer-lists",
  configureServer(server) {
    server.middlewares.use("/api/iptv", (req, res) => void iptvHandler(req, res));
    server.middlewares.use("/api/kino", (req, res) => void kinoHandler(req, res));
    server.middlewares.use("/api/list", (req, res) => void listHandler(req, res));
  },
};

export default defineConfig({
  plugins: [react(), lists],
  server: { port: 5199, fs: { allow: [".."] } },
  // The server's content policy only allows fonts from files, so don't inline the small ones.
  build: { target: "es2023", chunkSizeWarningLimit: 700, assetsInlineLimit: 0 },
});
