import { useQuery } from "@tanstack/react-query";
import { useMemo } from "react";
import { mergeHubs, titleKey } from "../lists/copies.ts";
import { useChannels, useDeck, useLibrary, useOwned, useWatchlist } from "../state/library.tsx";
import { useServer } from "../state/session.ts";
import { isWatched } from "../plex/types.ts";
import { Empty, Failure, Loading, PosterShelf, Shelf, StillCard } from "../ui/cards.tsx";
import { Hero } from "../ui/hero.tsx";
import { morePath } from "./lists.tsx";
import { ChannelTile } from "./channels.tsx";

export function Home() {
  const server = useServer(), hubs = useQuery({ queryKey: ["home", server.id], queryFn: () => server.home() }), deck = useDeck();
  const channels = useChannels().filter((c) => c.contents?.items.length), watchlist = useOwned(useWatchlist().data).flatMap((w) => w.owned ?? []);
  const { index } = useLibrary(), rows = useMemo(() => (index.merging ? mergeHubs(hubs.data ?? [], (i) => index.unique(i)) : (hubs.data ?? []).map((h) => ({ ...h, keys: h.key ? [h.key] : [] }))), [hubs.data, index]);
  // Recent, unwatched and with a backdrop.
  const featured = useMemo(() => [...new Map(rows.flatMap((h) => h.Metadata ?? []).filter((i) => (i.type === "movie" || i.type === "show") && i.art && !isWatched(i)).map((i) => [titleKey(i) ?? i.ratingKey, i])).values()].sort((a, b) => (b.addedAt ?? 0) - (a.addedAt ?? 0)).slice(0, 6), [rows]);
  if (hubs.isPending) return <main className="page"><Loading /></main>;
  if (hubs.isError) return <main className="page"><Failure error={hubs.error} retry={() => void hubs.refetch()} /></main>;
  return (
    <main className="page has-hero">
      {featured.length > 0 && <Hero items={featured} />}
      <div className="rows">
        {deck.length > 0 && <Shelf title="Continue watching">{deck.map((i) => <StillCard key={i.ratingKey} item={i} deck />)}</Shelf>}
        {channels.length > 0 && <Shelf title="Channels" to="/channels">{channels.map(({ channel, contents }) => <ChannelTile key={channel.id} channel={channel} art={contents!.items.find((i) => i.art)?.art} />)}</Shelf>}
        {watchlist.length > 0 && <PosterShelf title="On your watchlist" items={watchlist} to="/watchlist" />}
        {rows.map((h) => <PosterShelf key={h.hubIdentifier} title={h.title} items={h.Metadata!} to={h.more ? morePath(h.title, h.keys) : undefined} />)}
      </div>
      {!hubs.data.length && <Empty title="Nothing here yet" detail="Add films or series to this server and they'll show up here." />}
    </main>
  );
}
