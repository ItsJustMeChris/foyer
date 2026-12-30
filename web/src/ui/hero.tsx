import { Fragment, type ReactNode, useEffect, useState } from "react";
import { Link } from "react-router";
import { useServer } from "../state/session.ts";
import { backdrop, clearLogo, displayTitle, episodeCode, type Item, onDeck, runtime } from "../plex/types.ts";
import { type Copy, type Quality, rangeLabel, resolutionLabel } from "../lists/copies.ts";
import { useQuality } from "../state/library.tsx";
import { useAmbient } from "./ambient.tsx";
import { itemPath, Picture, usePlay } from "./cards.tsx";
import { Icon } from "./icons.tsx";

/** The title's own lettering when Plex has it, the billing face when it doesn't. */
export function TitleArt({ item, as: Tag = "h1" }: { item: Item; as?: "h1" | "h2" }) {
  const server = useServer(), logo = clearLogo(item), [broken, setBroken] = useState(false), title = displayTitle(item);
  return logo && !broken
    ? <Tag className="title-art"><img src={server.image(logo, 960, 400, true)} alt={title} onError={() => setBroken(true)} /></Tag>
    : <Tag className={`title-art type ${title.length > 26 ? "long" : title.length > 14 ? "mid" : ""}`}>{title}</Tag>;
}

export function Facts({ item, quality }: { item: Item; quality?: Quality }) {
  const known = useQuality(item), q = quality ?? known, score = item.rating ?? item.audienceRating;
  const facts: ReactNode[] = [episodeCode(item), item.year, item.contentRating && <span className="rated">{item.contentRating}</span>, item.type === "show" ? (item.childCount ? `${item.childCount} season${item.childCount > 1 ? "s" : ""}` : "") : runtime(item), item.Genre?.slice(0, 2).map((g) => g.tag).join(", "), score ? `${score.toFixed(1)} / 10` : "", q && resolutionLabel(q), q && rangeLabel(q)];
  return <p className="facts">{facts.filter(Boolean).map((f, i) => <Fragment key={i}><span>{f}</span> </Fragment>)}</p>;
}

export function PlayButton({ item, copy }: { item: Item; copy?: Copy }) {
  const play = usePlay(), deck = onDeck(item), target = deck ?? item;
  return <button className="button primary" onClick={() => void (copy ? play(copy.item, `?copy=${copy.id}`) : play(target))}><Icon name="play" size={18} />{target.viewOffset ? "Resume" : "Play"} {deck ? episodeCode(deck) : ""}</button>;
}

export function Hero({ items }: { items: Item[] }) {
  const [at, setAt] = useState(0), [held, setHeld] = useState(false), item = items[at % items.length]!;
  useAmbient(item.UltraBlurColors);
  useEffect(() => {
    if (held || items.length < 2 || matchMedia("(prefers-reduced-motion: reduce)").matches) return;
    const timer = setTimeout(() => setAt((n) => (n + 1) % items.length), 9000);
    return () => clearTimeout(timer);
  }, [at, held, items.length]);
  return (
    <section className="hero" aria-roledescription="carousel" aria-label="Featured" onPointerEnter={(e) => e.pointerType === "mouse" && setHeld(true)} onPointerLeave={() => setHeld(false)} onFocus={() => setHeld(true)} onBlur={() => setHeld(false)}>
      <div className="backdrop" key={item.ratingKey}><Picture path={backdrop(item)} width={1600} height={900} eager /></div>
      <div className="lead" key={`lead-${item.ratingKey}`}>
        <TitleArt item={item} as="h2" /><Facts item={item} />{item.summary && <p className="summary">{item.summary}</p>}
        <div className="actions"><PlayButton item={item} /><Link className="button quiet" to={itemPath(item)} viewTransition>Details</Link></div>
      </div>
      {items.length > 1 && <div className="pager">{items.map((i, n) => <button key={i.ratingKey} aria-label={`Show ${displayTitle(i)}`} aria-current={n === at % items.length} onClick={() => setAt(n)}><i /></button>)}</div>}
    </section>
  );
}
