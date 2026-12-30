// Serves the built app and the list endpoint. No dependencies.
import { createReadStream } from "node:fs";
import { stat } from "node:fs/promises";
import { createServer } from "node:http";
import { extname, join, normalize, sep } from "node:path";
import { fileURLToPath } from "node:url";
import { kinoHandler } from "./kino.mjs";
import { iptvHandler } from "./iptv.mjs";
import { listHandler } from "./lists.mjs";

const root = fileURLToPath(new URL("../dist", import.meta.url)), port = Number(process.env.PORT ?? 8080), host = process.env.HOST ?? "0.0.0.0";
const types = { ".html": "text/html; charset=utf-8", ".js": "text/javascript", ".css": "text/css", ".json": "application/json", ".png": "image/png", ".jpg": "image/jpeg", ".svg": "image/svg+xml", ".woff2": "font/woff2", ".webmanifest": "application/manifest+json" };

createServer(async (req, res) => {
  const path = new URL(req.url, "http://localhost").pathname;
  if (path === "/api/kino") return kinoHandler(req, res);
  if (path.startsWith("/api/iptv/")) return iptvHandler(req, res);
  if (path === "/api/list") return listHandler(req, res);
  if (path === "/healthz") return res.end("ok");
  if (req.method !== "GET" && req.method !== "HEAD") { res.writeHead(405); return res.end(); }
  let file;
  try { file = normalize(join(root, decodeURIComponent(path))); } catch { res.writeHead(400); return res.end(); }
  const found = file.startsWith(root + sep) && (await stat(file).catch(() => null))?.isFile();
  if (!found && extname(path)) { res.writeHead(404); return res.end("Not found"); }
  if (!found) file = join(root, "index.html"); // Client-side routes.
  res.writeHead(200, {
    "Content-Type": types[extname(file)] ?? "application/octet-stream",
    "Cache-Control": path.startsWith("/assets/") ? "public, max-age=31536000, immutable" : "no-cache",
    "X-Content-Type-Options": "nosniff", "Referrer-Policy": "no-referrer", "X-Frame-Options": "DENY",
    // Media, images and API calls go to whichever Plex server the user owns, so those stay open. Scripts don't.
    "Content-Security-Policy": "default-src 'self'; script-src 'self' 'wasm-unsafe-eval'; style-src 'self' 'unsafe-inline'; img-src * data: blob:; media-src * blob:; connect-src *; worker-src 'self' blob:; frame-ancestors 'none'; base-uri 'self'; form-action 'self'",
  });
  if (req.method === "HEAD") return res.end();
  createReadStream(file).on("error", () => res.destroy()).pipe(res);
}).listen(port, host, () => console.log(`Foyer is on http://localhost:${port}`));
// As the first process in a container, Node gets no default handling of these.
for (const signal of ["SIGINT", "SIGTERM"]) process.on(signal, () => process.exit(0));
