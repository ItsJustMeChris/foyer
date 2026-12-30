const paths = {
  antenna: "M12 12a2 2 0 1 0 0-4 2 2 0 1 0 0 4ZM12 12l-3 9m3-9 3 9M8 6a6 6 0 0 0 0 8m8-8a6 6 0 0 1 0 8M5 3a10 10 0 0 0 0 14M19 3a10 10 0 0 1 0 14",
  star: "M12 2.7 15 9l6.8 1-5 4.8L18 21l-6-3.2L6 21l1.2-6.2-5-4.8L9 9z",
  refresh: "M20 10a8 8 0 1 0 0 5M20 4v6h-6",
  guide: "M3 5h18v16H3zM7 3v4m10-4v4M3 10h18m-13 4h2m4 0h2m-8 3h2",

  play: "M7 4.6v14.8c0 .8.9 1.3 1.6.8l11-7.4c.6-.4.6-1.2 0-1.6l-11-7.4c-.7-.5-1.6 0-1.6.8Z", pause: "M7 4.5h3.2v15H7zM13.8 4.5H17v15h-3.2z",
  search: "M10.8 4.2a6.6 6.6 0 1 0 0 13.2 6.6 6.6 0 0 0 0-13.2ZM15.7 15.7l4.6 4.6", home: "M4 10.6 12 4l8 6.6V20h-5.4v-5.6H9.4V20H4z", library: "M4.5 5v14M9 5v14M13.2 5.6l5 13.2", channels: "M4 5h7v6H4zM13 5h7v6h-7zM4 13h7v6H4zM13 13h7v6h-7z",
  user: "M12 4.2a3.9 3.9 0 1 0 0 7.8 3.9 3.9 0 0 0 0-7.8ZM4.6 20c.6-3.7 3.6-5.6 7.4-5.6s6.800 1.900 7.400 5.600", check: "m5 12.600 4.600 4.600L19 7.400", plus: "M12 5v14M5 12h14", more: "M5.500 12h.010M12 12h.010M18.500 12h.010",
  left: "m14.500 5-7 7 7 7", right: "m9.500 5 7 7-7 7", down: "m6 9.500 6 6 6-6", up: "m6 14.500 6-6 6 6", close: "m6 6 12 12M18 6 6 18", edit: "M4 7h9M17 7h3M4 17h3M11 17h9M13 4.500h4v5h-4zM7 14.500h4v5H7z", bookmark: "M6.500 4h11v16L12 15.800 6.500 20z",
  volume: "M4 9.500v5h3.500l4.500 4v-13l-4.500 4zM15.500 9a4.200 4.200 0 0 1 0 6M18 6.500a7.800 7.800 0 0 1 0 11", mute: "M4 9.500v5h3.500l4.500 4v-13l-4.500 4zM16 9.500l5 5M21 9.500l-5 5", full: "M4 9V4h5M20 9V4h-5M4 15v5h5M20 15v5h-5", unfull: "M9 4v5H4M15 4v5h5M9 20v-5H4M15 20v-5h5",
  pip: "M3.500 5h17v14h-17zM12 12h6v4.500h-6z", captions: "M3.500 5h17v14h-17zM10.500 10.500a2.200 2.200 0 1 0 0 3M17 10.500a2.200 2.200 0 1 0 0 3", audio: "M5 10v4M9 6.500v11M13 9v6M17 4.500v15M21 10v4", gauge: "M4.500 17.500a8.500 8.500 0 1 1 15 0M12 14l4-5", chapters: "M4 6h2M9 6h11M4 12h2M9 12h11M4 18h2M9 18h11",
  back10: "M7.500 5.500 4 8.800l3.500 3.300M4.500 8.800H14a5.600 5.600 0 0 1 0 11.200H8", ahead10: "M16.500 5.500 20 8.800l-3.500 3.300M19.500 8.800H10a5.600 5.600 0 0 0 0 11.200h6", next: "M5 5.200v13.600L15 12zM18.500 5v14", info: "M12 4a8 8 0 1 0 0 16 8 8 0 0 0 0-16ZM12 11v5M12 8h.010", trash: "M5 7h14M10 7V4.500h4V7M7 7l.800 12.500h8.400L17 7", warn: "M12 4.500 3.500 19.500h17zM12 10v4.500M12 17h.010",
  airplay: "M7 16H3.500V5h17v11H17M12 14l5 6H7z", link: "M10 14a4 4 0 0 0 5.700 0l3-3a4 4 0 0 0-5.700-5.700l-1 1M14 10a4 4 0 0 0-5.700 0l-3 3A4 4 0 0 0 11 18.700l1-1",
};
const solid = new Set(["play", "pause"]);
export type IconName = keyof typeof paths;
export const Icon = ({ name, size = 20 }: { name: IconName; size?: number }) => (
  <svg width={size} height={size} viewBox="0 0 24 24" aria-hidden="true" fill={solid.has(name) ? "currentColor" : "none"} stroke={solid.has(name) ? "none" : "currentColor"} strokeWidth={name === "more" ? 2.8 : 1.7} strokeLinecap="round" strokeLinejoin="round"><path d={paths[name]} /></svg>
);
