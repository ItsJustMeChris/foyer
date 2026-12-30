import { QueryClientProvider } from "@tanstack/react-query";
import { StrictMode, Suspense, lazy } from "react";
import { createRoot } from "react-dom/client";
import { createBrowserRouter, Navigate, useRouteError } from "react-router";
import { RouterProvider } from "react-router/dom";
import "@fontsource-variable/hanken-grotesk";
import "@fontsource-variable/sofia-sans-extra-condensed";
import "./styles/base.css";
import "./styles/ui.css";
import "./styles/pages.css";
import { ChannelEditor } from "./pages/channel-editor.tsx";
import { ChannelPage, ChannelsPage } from "./pages/channels.tsx";
import { Home } from "./pages/home.tsx";
import { ItemPage } from "./pages/item.tsx";
import { LibraryPage } from "./pages/library.tsx";
import { Browse, HubPage, Person, PlaylistPage, Playlists, Search, WatchlistPage } from "./pages/lists.tsx";
import { SettingsPage } from "./pages/settings.tsx";
import { Shell } from "./pages/shell.tsx";
import { launch, queries } from "./state/session.ts";
import { Failure, Loading } from "./ui/cards.tsx";

const LiveTV = lazy(() => import("./live/LiveTV.tsx"));
const Player = lazy(() => import("./player/Player.tsx"));
const Broken = () => { const error = useRouteError(); console.error(error); return <main className="page"><Failure error={error} retry={() => location.reload()} /></main>; };

const router = createBrowserRouter([{
  element: <Shell />, errorElement: <Broken />, children: [
    { index: true, element: <Home /> },
    { path: "live", element: <Suspense fallback={<Loading />}><LiveTV /></Suspense> },
    { path: "library/:key", element: <LibraryPage /> }, { path: "browse", element: <Browse /> }, { path: "item/:key", element: <ItemPage /> }, { path: "person/:id", element: <Person /> },
    { path: "search", element: <Search /> }, { path: "more", element: <HubPage /> }, { path: "playlists", element: <Playlists /> }, { path: "playlist/:key", element: <PlaylistPage /> }, { path: "watchlist", element: <WatchlistPage /> },
    { path: "channels", element: <ChannelsPage /> }, { path: "channel/:id", element: <ChannelPage /> }, { path: "channel/:id/edit", element: <ChannelEditor /> },
    { path: "settings", element: <SettingsPage /> }, { path: "play/:key", element: <Suspense fallback={<div className="player"><Loading /></div>}><Player /></Suspense> },
    { path: "*", element: <Navigate to="/" replace /> },
  ],
}]);

void launch();
createRoot(document.getElementById("root")!).render(<StrictMode><QueryClientProvider client={queries}><RouterProvider router={router} /></QueryClientProvider></StrictMode>);
