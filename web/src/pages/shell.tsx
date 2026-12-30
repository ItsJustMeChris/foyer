import { type MouseEvent, useEffect, useState } from "react";
import { Navigate, Link, NavLink, Outlet, ScrollRestoration, useLocation, useMatch, useNavigate, useSearchParams } from "react-router";
import type { Channel } from "../lists/channels.ts";
import { userName } from "../plex/types.ts";
import { LibraryProvider, useSections } from "../state/library.tsx";
import { connect, openUsers, session, signOut } from "../state/session.ts";
import { settings } from "../state/settings.ts";
import { notice, report } from "../state/store.ts";
import { Icon, type IconName } from "../ui/icons.tsx";
import { MenuHost, openMenu } from "../ui/menu.tsx";
import { useSearching } from "./lists.tsx";
import { SignIn } from "./sign-in.tsx";

export function Shell() {
  const { phase, server } = session.use(), { text } = notice.use(), path = useLocation().pathname;
  const id = useMatch("/channel/:id")?.params.id, channel = settings.use().channels.find((c) => c.id === id), playing = path.startsWith("/play/");
  // Live TV has its own source and works even without a Plex or Kino account.
  if (/^\/live\/?$/.test(path)) return <>
    {phase === "ready" && server ? <TopBar /> : <header className="bar live-standalone"><Link className="brand" to="/">Foyer</Link><Link className="leave" to="/"><Icon name="left" size={17} />Sign in</Link></header>}
    <Outlet />
    {phase === "ready" && server && <><TabBar /><MenuHost /></>}
    <div className="notice" role="status" data-on={!!text}>{text}</div>
  </>;
  if (phase !== "ready" || !server) return <><div className="ambient" /><SignIn /></>;
  if (!server.personal && /^\/(channels?|watchlist|playlists?|person|more)(\/|$)/.test(path)) return <Navigate to="/" replace />;
  return (
    <LibraryProvider key={server.id}>
      <div className="ambient" />
      {!playing && (channel ? <ChannelBar channel={channel} /> : <TopBar />)}
      <Outlet />
      {!playing && <TabBar />}
      <MenuHost />
      <div className="notice" role="status" data-on={!!text}>{text}</div>
      {/* Every page opened from its address has the key "default", so tell those apart by path. */}
      <ScrollRestoration getKey={(at) => (at.key === "default" ? at.pathname : at.key)} />
    </LibraryProvider>
  );
}

function useScrolled() {
  const [on, set] = useState(false);
  useEffect(() => { const look = () => set(scrollY > 24); look(); addEventListener("scroll", look, { passive: true }); return () => removeEventListener("scroll", look); }, []);
  return on;
}

function useAccountMenu() {
  const go = useNavigate(), { user, users, servers, server } = session.use();
  return (e: MouseEvent<HTMLElement>) => openMenu(e, [
    { heading: userName(user) }, !!server?.personal && { label: "Watchlist", icon: "bookmark", act: () => go("/watchlist") }, !!server?.personal && { label: "Playlists", icon: "chapters", act: () => go("/playlists") }, { label: "Settings", icon: "edit", act: () => go("/settings") },
    servers.length > 1 && "divider", ...(servers.length > 1 ? servers.map((s) => ({ label: s.name, checked: s.clientIdentifier === server?.id, act: () => void connect(s.clientIdentifier) })) : []),
    "divider", users.length > 1 && { label: "Switch user", icon: "user" as const, act: () => void openUsers().catch(report) }, { label: "Sign out", icon: "close", act: signOut },
  ]);
}

const Avatar = () => { const { user } = session.use(), open = useAccountMenu(), name = userName(user); return <button className="avatar" aria-label="Account" onClick={open}>{user?.thumb ? <img src={user.thumb} alt="" /> : name[0]?.toUpperCase()}</button>; };

function TopBar() {
  const scrolled = useScrolled(), sections = useSections(), { server } = session.use();
  const live = /^\/live\/?$/.test(useLocation().pathname);
  return (
    <header className="bar" data-solid={scrolled}>
      <Link to="/" className="brand" viewTransition>Foyer</Link>
      <nav aria-label="Main">
        <NavLink to="/" end viewTransition>Home</NavLink>
        {sections.slice(0, 4).map((s) => <NavLink key={s.key} to={`/library/${s.key}`} viewTransition>{s.title}</NavLink>)}
        {sections.length > 4 && <NavLink to="/browse" viewTransition>More</NavLink>}
        {server?.personal && <NavLink to="/channels" viewTransition>Channels</NavLink>}
        <NavLink to="/live" viewTransition>Live TV</NavLink>
      </nav>
      {!live && <SearchBox />}<Avatar />
    </header>
  );
}

function SearchBox() {
  const go = useNavigate(), here = useLocation().pathname === "/search", searching = useSearching(), [params] = useSearchParams(), text = here ? (params.get("q") ?? "") : "";
  useEffect(() => {
    const key = (e: KeyboardEvent) => { if (e.key === "/" && !(e.target as HTMLElement).closest("input, textarea, [contenteditable]")) { e.preventDefault(); document.querySelector<HTMLInputElement>(".search input")?.focus(); } };
    addEventListener("keydown", key); return () => removeEventListener("keydown", key);
  }, []);
  return (
    <form className="search" role="search" data-searching={searching} onSubmit={(e) => e.preventDefault()}>
      <Icon name="search" size={18} />
      <input type="search" value={text} placeholder="Search" aria-label="Search your library" autoComplete="off" onFocus={() => !here && go("/search")} onChange={(e) => go(`/search?q=${encodeURIComponent(e.target.value)}`, { replace: here })} />
      <kbd>/</kbd>
    </form>
  );
}

export const tabs = [["", "Home"], ["films", "Films"], ["series", "Series"], ["new", "New"]] as const;
/** Inside a channel the bar belongs to the channel. */
function ChannelBar({ channel }: { channel: Channel }) {
  const scrolled = useScrolled(), [params] = useSearchParams(), tab = params.get("tab") ?? "";
  return (
    <header className="bar in-channel" data-solid={scrolled} style={{ "--accent": channel.accent, "--ink": channel.ink } as React.CSSProperties}>
      <Link to="/" className="leave" viewTransition aria-label="Back to Foyer"><Icon name="left" size={18} /><span>Foyer</span></Link>
      <Link to={`/channel/${channel.id}`} className={`wordmark ${channel.style}`}>{channel.wordmark}</Link>
      <nav aria-label={channel.name}>{tabs.map(([key, label]) => <Link key={key} to={key ? `?tab=${key}` : "?"} replace aria-current={tab === key ? "page" : undefined}>{label}</Link>)}</nav>
      <Link className="icon-button" to={`/channel/${channel.id}/edit`} aria-label="Edit channel" title="Edit channel"><Icon name="edit" /></Link><Avatar />
    </header>
  );
}

function TabBar() {
  const { server } = session.use();
  const items: [string, string, IconName][] = [["/", "Home", "home"], ["/browse", "Library", "library"], ["/live", "Live TV", "antenna"], ["/channels", "Channels", "channels"], ["/search", "Search", "search"]];
  return <nav className="tabs" aria-label="Main">{items.filter(([to]) => server?.personal || to !== "/channels").map(([to, label, icon]) => <NavLink key={to} to={to} end={to === "/"}><Icon name={icon} size={22} /><span>{label}</span></NavLink>)}</nav>;
}
