import { type MouseEvent, useEffect, useLayoutEffect, useRef } from "react";
import { createStore } from "../state/store.ts";
import { Icon, type IconName } from "./icons.tsx";

export type MenuItem = { label: string; icon?: IconName; checked?: boolean; hint?: string; act: () => void } | "divider" | { heading: string };
const menu = createStore<{ items?: MenuItem[]; x: number; y: number; end: boolean; up: boolean; from?: HTMLElement }>({ x: 0, y: 0, end: false, up: false });
export const closeMenu = () => { const { from, items } = menu.get(); if (items) { menu.set({ items: undefined }); from?.focus({ preventScroll: true }); } };

/** Opens under the button that was pressed, or at the pointer for a right-click. */
export function openMenu(e: MouseEvent<HTMLElement>, items: (MenuItem | false | undefined)[]) {
  e.preventDefault(); e.stopPropagation();
  const from = e.currentTarget, r = from.getBoundingClientRect(), list = items.filter((i) => !!i) as MenuItem[];
  if (menu.get().from === from && menu.get().items && e.type !== "contextmenu") return closeMenu();
  if (e.type === "contextmenu") return menu.set({ items: list, x: e.clientX, y: e.clientY, end: false, up: false, from });
  const end = r.left + r.width / 2 > innerWidth / 2, up = r.top > innerHeight * 0.6;
  menu.set({ items: list, x: end ? r.right : r.left, y: up ? r.top - 8 : r.bottom + 8, end, up, from });
}

export function MenuHost() {
  const { items, x, y, end, up } = menu.use(), ref = useRef<HTMLDivElement>(null);
  useLayoutEffect(() => {
    const el = ref.current;
    if (!el || !items) return;
    // Rendered in the top layer, so it also shows above the full-screen player.
    el.showPopover();
    const { width: w, height: h } = el.getBoundingClientRect(), clamp = (v: number, max: number) => Math.max(10, Math.min(v, max - 10));
    el.style.left = `${clamp(end ? x - w : x, innerWidth - w)}px`;
    el.style.top = `${clamp(up ? y - h : y, innerHeight - h)}px`;
    (el.querySelector<HTMLElement>("[aria-checked=true]") ?? el.querySelector("button"))?.focus();
  }, [items, x, y, end, up]);
  useEffect(() => {
    if (!items) return;
    const outside = (e: Event) => { if (!ref.current?.contains(e.target as Node) && !menu.get().from?.contains(e.target as Node)) closeMenu(); };
    addEventListener("pointerdown", outside, true); addEventListener("resize", closeMenu); addEventListener("popstate", closeMenu);
    return () => { removeEventListener("pointerdown", outside, true); removeEventListener("resize", closeMenu); removeEventListener("popstate", closeMenu); };
  }, [items]);
  if (!items) return null;
  return (
    <div ref={ref} popover="manual" className="menu" role="menu" onKeyDown={(e) => {
      e.stopPropagation();
      const all = [...e.currentTarget.querySelectorAll("button")], at = all.indexOf(document.activeElement as HTMLButtonElement);
      if (e.key === "Escape" || e.key === "Tab") { e.preventDefault(); closeMenu(); }
      const step = { ArrowDown: 1, ArrowUp: -1 }[e.key];
      if (step) { e.preventDefault(); all[(at + step + all.length) % all.length]?.focus(); }
    }}>
      {items.map((item, i) => item === "divider" ? <hr key={i} /> : "heading" in item ? <p key={i}>{item.heading}</p> : (
        <button key={i} role={item.checked === undefined ? "menuitem" : "menuitemradio"} aria-checked={item.checked} onClick={() => { closeMenu(); item.act(); }}>
          {item.checked !== undefined ? <span className="tick">{item.checked && <Icon name="check" size={16} />}</span> : item.icon && <Icon name={item.icon} size={17} />}
          <span>{item.label}</span>{item.hint && <small>{item.hint}</small>}
        </button>
      ))}
    </div>
  );
}
