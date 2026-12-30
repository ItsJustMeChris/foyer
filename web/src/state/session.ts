import { QueryClient } from "@tanstack/react-query";
import { clear } from "idb-keyval";
import { type Pin, PlexError, plexTV, PlexProvider } from "../plex/api.ts";
import type { MediaProvider, ProviderID } from "../providers/provider.ts";
import { KinoProvider, kinoRequest, KinoError } from "../providers/kino.ts";
import type { ServerInfo, User } from "../plex/types.ts";
import { createStore } from "./store.ts";

export const queries = new QueryClient({ defaultOptions: { queries: { staleTime: 60_000, gcTime: 30 * 60_000, retry: (n, e) => n < 1 && !(e instanceof PlexError && e.status >= 400 && e.status < 500), refetchOnWindowFocus: false } } });

/** What is remembered between visits. */
const account = createStore<{ provider?: ProviderID; owner?: string; token?: string; user?: User; server?: string }>({}, "foyer.account");
export interface Session { phase: "loading" | "signedOut" | "users" | "connecting" | "ready" | "failed"; error?: string; user?: User; users: User[]; servers: ServerInfo[]; server?: MediaProvider }
export const session = createStore<Session>({ phase: "loading", users: [], servers: [] });
export function useServer(): MediaProvider { const { server } = session.use(); if (!server) throw new Error("No server"); return server; }
export const plexToken = () => account.get().token ?? "";

const fail = (e: unknown) => (e instanceof PlexError && e.status === 401 ? signOut() : session.set({ phase: "failed", error: (e as Error).message }));

function kinoExpired() {
  if (session.get().server?.provider === "kino") signOut();
}

export async function launch() {
  window.addEventListener("foyer:kino-expired", kinoExpired);
  if (import.meta.env.DEV && new URLSearchParams(location.search).has("demo")) sessionStorage.setItem("foyer.demo", "1");
  if (import.meta.env.DEV && sessionStorage.getItem("foyer.demo")) return openDemo();
  if (account.get().provider === "kino") return connectKino();
  const { token, user } = account.get();
  if (!token) return session.set({ phase: "signedOut" });
  session.set({ user });
  await connect();
}

/** Development only: the stand-in server in /demo. */
export function openDemo() {
  sessionStorage.setItem("foyer.demo", "1");
  session.set({ phase: "ready", user: { id: 0, uuid: "demo", title: "Demo" }, server: new PlexProvider("foyer-demo", "Demo library", "http://127.0.0.1:32499", "demo", true) });
}

/** Waits for the user to approve Foyer on plex.tv. */
export async function finishSignIn(pin: Pin, signal: AbortSignal) {
  for (let tries = 0; tries < 400 && !signal.aborted; tries++) {
    await new Promise((r) => setTimeout(r, 1500));
    const { authToken } = await plexTV.checkPin(pin.id).catch((e: PlexError) => { if (e.status === 404) throw new PlexError("That sign-in expired. Try again."); return { authToken: null }; });
    if (signal.aborted) return;
    if (!authToken) continue;
    const user = await plexTV.user(authToken);
    if (signal.aborted) return;
    account.set({ provider: "plex", owner: authToken, token: authToken, user });
    session.set({ user });
    const users = await plexTV.homeUsers(authToken).catch(() => []);
    return users.length > 1 ? session.set({ phase: "users", users }) : connect();
  }
  if (!signal.aborted) throw new PlexError("That sign-in expired. Try again.");
}

export async function chooseUser(user: User, pin?: string) {
  const { owner } = account.get();
  if (!owner) return;
  const token = await plexTV.switchUser(user, pin, owner);
  account.set({ token, user });
  session.set({ user });
  queries.clear();
  await connect();
}
export async function openUsers() { const { owner } = account.get(); if (owner) session.set({ users: await plexTV.homeUsers(owner), phase: "users" }); }

export async function connectKino() {
  try {
    await kinoRequest("session");
    queries.clear();
    account.set({ provider: "kino", owner: undefined, token: undefined, user: undefined, server: undefined });
    session.set({ phase: "ready", server: new KinoProvider(), user: { id: 0, title: "Kino.watch", uuid: "kino" }, servers: [], users: [], error: undefined });
  } catch (e) { if (e instanceof KinoError && e.status === 401) signOut(); else fail(e); }
}

export async function connect(id?: string) {
  if (account.get().provider === "kino") return connectKino();
  const { token = "", server: last } = account.get();
  session.set({ phase: "connecting", error: undefined });
  try {
    const servers = await plexTV.servers(token), wanted = id ?? last;
    session.set({ servers });
    if (!servers.length) throw new PlexError("This account has no Plex servers. Set one up, or ask a friend to share theirs.");
    const order = servers.toSorted((a, b) => Number(b.clientIdentifier === wanted) - Number(a.clientIdentifier === wanted) || Number(b.owned) - Number(a.owned) || Number(b.presence) - Number(a.presence));
    let why: unknown;
    for (const info of id ? order.slice(0, 1) : order) {
      try {
        const server = await PlexProvider.connect(info);
        if (session.get().server?.id !== server.id) queries.clear();
        account.set({ server: server.id });
        return session.set({ phase: "ready", server });
      } catch (e) { why ??= e; }
    }
    throw why;
  } catch (e) { fail(e); }
}

export function signOut() {
  sessionStorage.removeItem("foyer.demo");
  if (account.get().provider === "kino") void kinoRequest("logout").catch(() => {});
  account.set({ provider: undefined, owner: undefined, token: undefined, user: undefined, server: undefined });
  queries.clear();
  void clear().catch(() => {});
  session.set({ phase: "signedOut", user: undefined, users: [], servers: [], server: undefined, error: undefined });
}
