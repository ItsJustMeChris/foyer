import { useSyncExternalStore } from "react";

/** A value React can subscribe to, optionally kept in localStorage. */
export function createStore<T extends object>(initial: T, key?: string) {
  let value = initial;
  if (key) try { value = { ...initial, ...JSON.parse(localStorage.getItem(key) ?? "{}") }; } catch { /* unreadable: start fresh */ }
  const listeners = new Set<() => void>();
  const store = {
    get: () => value,
    set(change: Partial<T>) {
      value = { ...value, ...change };
      if (key) try { localStorage.setItem(key, JSON.stringify(value)); } catch { notify("This browser is out of storage, so that change won't be remembered."); }
      listeners.forEach((l) => l());
    },
    use: () => useSyncExternalStore((l) => (listeners.add(l), () => listeners.delete(l)), store.get),
  };
  return store;
}

// ---- Notices: a short message at the bottom of the window ----
export const notice = createStore<{ text?: string }>({});
let timer: ReturnType<typeof setTimeout>;
export function notify(text: string) { notice.set({ text }); clearTimeout(timer); timer = setTimeout(() => notice.set({ text: undefined }), 4500); }
export const report = (e: unknown) => notify(e instanceof Error ? e.message : "Something went wrong.");
