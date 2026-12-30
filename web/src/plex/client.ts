export class PlexError extends Error { constructor(message: string, readonly status = 0) { super(message); } }

export const clientID = (() => {
  let id = globalThis.localStorage?.getItem("foyer.client");
  // randomUUID needs a secure context, and people do host this on plain http at home.
  if (!id) { id = Array.from(crypto.getRandomValues(new Uint8Array(16)), (b) => b.toString(16).padStart(2, "0")).join(""); globalThis.localStorage?.setItem("foyer.client", id); }
  return id;
})();
const browser = /Edg\//.test(navigator.userAgent) ? "Edge" : /Firefox\//.test(navigator.userAgent) ? "Firefox" : /Chrome\//.test(navigator.userAgent) ? "Chrome" : "Safari";
/** Sent in the query, not headers, so GETs skip the CORS preflight. */
export const identity = { "X-Plex-Client-Identifier": clientID, "X-Plex-Product": "Foyer", "X-Plex-Version": "0.1.0", "X-Plex-Platform": browser, "X-Plex-Device": "Web", "X-Plex-Device-Name": `Foyer (${browser})` };

export type Query = Record<string, string | number | undefined>;
export function withQuery(url: string, query: Query) {
  const text = Object.entries(query).filter(([, v]) => v !== undefined).map(([k, v]) => `${encodeURIComponent(k)}=${encodeURIComponent(String(v))}`).join("&");
  return text ? url + (url.includes("?") ? "&" : "?") + text : url;
}
export async function call(url: string, label: string, method = "GET", signal?: AbortSignal): Promise<Response> {
  let res: Response;
  try { res = await fetch(url, { method, headers: { Accept: "application/json" }, signal, referrerPolicy: "no-referrer" }); }
  catch (e) { if ((e as Error).name === "AbortError") throw e; throw new PlexError(`Can't reach ${label}. Check that it's running and online.`); }
  if (res.ok) return res;
  if (res.status === 401) throw new PlexError("Your Plex sign-in is no longer valid. Sign in again.", 401);
  if (res.status === 503) { const body = await res.json().catch(() => null); if (body?.Response?.title === "Maintenance") throw new PlexError(body.Response.status, 503); }
  throw new PlexError(`${label} answered with an error (HTTP ${res.status}).`, res.status);
}
