import { useEffect, useMemo, useRef, useState } from "react";
import { Icon } from "../ui/icons.tsx";
import { displayName, type Group, type Source } from "./api.ts";

export interface Scope { group?: string; region?: string }
type Props = { source: Source; scope: Scope; onSelect: (scope: Scope) => void };
const countries = new Intl.DisplayNames(["en"], { type: "region", fallback: "none" });
const country = (code: string) => /^[A-Z]{2}$/.test(code) ? countries.of(code === "UK" ? "GB" : code) || code : code;
const fold = (s: string) => s.normalize("NFKD").replace(/\p{M}/gu, "").toLowerCase();
const nameOf = (g: Group) => [g.region, displayName(g.label || g.name), g.quality].filter(Boolean).join(" · ");
export function scopeName(source: Source, scope: Scope) {
  const selected = scope.group && source.groups.find(g => g.id === scope.group);
  return selected ? nameOf(selected) : scope.region ? country(scope.region) : "All stations";
}

export function Groups(props: Props) {
  const [open, setOpen] = useState(false);
  const name = scopeName(props.source, props.scope);
  return <>
    <button className="tv-group" aria-label="Station group" aria-haspopup="dialog" aria-expanded={open}
      title={name} onClick={() => setOpen(true)}>
      <Icon name="channels" size={16}/><span>{name}</span><Icon name="down" size={15}/>
    </button>
    {open && <GroupPicker {...props} close={() => setOpen(false)} />}
  </>;
}

// Thousands of feeds can share hundreds of provider groups. Work on the small
// category index locally, limiting the visible results without a second station fetch.
function GroupPicker({ source, scope, onSelect, close }: Props & { close: () => void }) {
  const dialog = useRef<HTMLDialogElement>(null), results = useRef<HTMLDivElement>(null);
  const search = useRef<HTMLInputElement>(null);
  const [query, setQuery] = useState(""), [limit, setLimit] = useState(50);
  const [region, selectRegion] = useState(scope.region || source.groups.find(g => g.id === scope.group)?.region || "");
  const { regions, index } = useMemo(() => {
    const totals = new Map<string, number>();
    const index = source.groups.map(group => {
      if (group.region) totals.set(group.region, (totals.get(group.region) || 0) + group.count);
      const terms = [nameOf(group), group.name, group.region && country(group.region)].join(" ");
      return { group, terms: fold(terms) };
    });
    const regions = [...totals].map(([id, count]) => ({ id, count, name: country(id) }))
      .sort((a,b) => b.count - a.count || a.name.localeCompare(b.name));
    return { regions, index };
  }, [source.groups]);
  const words = fold(query.trim()).split(/\s+/);
  const groups = index.filter(g => (!region || region === g.group.region) && words.every(w => g.terms.includes(w)));
  function choose(next: Scope) {
    onSelect(next);
    close();
  }
  useEffect(() => {
    const node = dialog.current!;
    node.showModal();
    search.current?.focus({preventScroll: true});
    return () => node.close();
  }, []);
  useEffect(() => {
    setLimit(50);
    if (results.current) results.current.scrollTop = 0;
  }, [region, query]);
  return <dialog ref={dialog} className="dialog tv-picker" aria-label="Browse stations"
    onCancel={e => {e.stopPropagation(); close();}} onClick={e => { if (e.target === e.currentTarget) close(); }}
    onKeyDown={e => {
      e.stopPropagation();
      if (e.key === "Escape") { e.preventDefault(); close(); return; }
      if (e.key !== "ArrowUp" && e.key !== "ArrowDown") return;
      const panel = (e.target as HTMLElement).closest(".tv-regions") || results.current;
      if (!panel) return;
      const buttons = Array.from(panel.querySelectorAll("button"));
      const i = buttons.indexOf(e.target as HTMLButtonElement);
      e.preventDefault();
      if (e.key === "ArrowUp" && i <= 0) search.current?.focus();
      else buttons[i + (e.key === "ArrowDown" ? 1 : -1)]?.focus();
    }}>
    <header>
      <h2>Browse stations</h2>
      <button className="icon-button" aria-label="Close groups" onClick={close}><Icon name="close"/></button>
    </header>
    <div className="tv-picker-top">
      <div className="search">
        <Icon name="search" size={18}/>
        <input type="search" aria-label="Find a group" ref={search} placeholder={region ? "Find a group in " + country(region) : "Find a group or country"}
          value={query} maxLength={128} onChange={e => setQuery(e.target.value)}
          onKeyDown={e => {if (e.key === "Enter" && groups[0]) choose({group: groups[0].group.id});}}/>
        {query && <button aria-label="Clear group search" onClick={() => {setQuery("");search.current?.focus();}}><Icon name="close" size={16}/></button>}
      </div>
      <button className="button quiet" onClick={() => choose({})}>All stations</button>
    </div>
    <div className="tv-picker-body">
      {regions.length > 0 && <div className="tv-regions" role="group" aria-label="Regions">
        <button aria-pressed={!region} onClick={() => selectRegion("")}>All regions <small>{source.count.toLocaleString()}</small></button>
        {regions.map(r => <button aria-pressed={region === r.id} key={r.id} title={r.id} onClick={() => selectRegion(r.id)}>
          <span>{r.name}</span><small>{r.count.toLocaleString()}</small>
        </button>)}
      </div>}
      <div className="tv-results" ref={results}>
        <div className="tv-group-head"><span>{groups.length.toLocaleString()} {groups.length === 1 ? "group" : "groups"}</span><span>Stations</span></div>
        {region && !query && <button className="tv-region-all" aria-pressed={region === scope.region} onClick={() => choose({region})}>
          <span>All stations in {country(region)}</span><Icon name="right" size={16}/>
        </button>}
        {groups.slice(0,limit).map(({group:g}) =>
          <button key={g.id} title={g.name} aria-pressed={g.id === scope.group} onClick={() => choose({group:g.id})}>
            {g.region && <span className="tv-code">{g.region}</span>}
            <span className="tv-group-title">{displayName(g.label || g.name)}</span>
            {g.quality && <span className="tv-quality">{g.quality}</span>}
            {g.id === scope.group && <Icon name="check" size={16}/>}
            <small>{g.count.toLocaleString()}</small>
          </button>)}
        {groups.length > limit && <button className="tv-group-more" onClick={() => setLimit(n => n+50)}>Show more groups <Icon name="down" size={16}/></button>}
        {!groups.length && <div className="tv-empty">No matching groups.
          {region && <button className="button quiet" onClick={() => selectRegion("")}>Search all regions</button>}</div>}
      </div>
    </div>
  </dialog>;
}
