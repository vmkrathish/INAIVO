import { useEffect, useRef, useState } from "react";
import type { Map as LMap, Marker } from "leaflet";
import { shopLocationError } from "@inaivo/contracts";
import { Button, Field } from "../ui.tsx";
import { DEFAULT_CENTER, DEFAULT_ZOOM, L, makeMap, PIN_ZOOM, pinIcon, six } from "./leaflet-base.ts";

interface Hit { display_name: string; lat: string; lon: string }
interface Props {
  latitude: string; longitude: string;
  /** Used to pre-fill the address search from the shop's address fields. */
  addressHint?: string;
  onChange: (latitude: string, longitude: string) => void;
}

/** Optional shop location: click the map, drag the pin, search an address, or type the numbers. Nothing is selected until the admin does one of these; there is no GPS prompt. */
export default function ShopLocationPicker({ latitude, longitude, addressHint, onChange }: Props) {
  const el = useRef<HTMLDivElement>(null), map = useRef<LMap | null>(null), pin = useRef<Marker | null>(null), cb = useRef(onChange);
  cb.current = onChange;
  const [query, setQuery] = useState(""), [hits, setHits] = useState<Hit[] | null>(null), [busy, setBusy] = useState(false), [msg, setMsg] = useState<string | null>(null);
  const bad = shopLocationError(latitude, longitude);

  const put = (lat: number, lng: number, zoom?: number) => {
    const m = map.current; if (!m) return;
    if (!pin.current) {
      pin.current = L.marker([lat, lng], { draggable: true, icon: pinIcon(), keyboard: true, title: "Shop location. Drag to move." }).addTo(m);
      pin.current.on("dragend", () => { const p = pin.current!.getLatLng(); cb.current(six(p.lat), six(p.lng)); });
    } else pin.current.setLatLng([lat, lng]);
    if (zoom) m.setView([lat, lng], zoom);
  };

  useEffect(() => {                                    // create the map once
    if (!el.current || map.current) return;
    const lat = Number(latitude), lng = Number(longitude), has = latitude !== "" && longitude !== "" && !shopLocationError(latitude, longitude);
    const m = map.current = makeMap(el.current, has ? [lat, lng] : DEFAULT_CENTER, has ? PIN_ZOOM : DEFAULT_ZOOM);
    if (has) put(lat, lng);
    m.on("click", e => { put(e.latlng.lat, e.latlng.lng); cb.current(six(e.latlng.lat), six(e.latlng.lng)); });
    setTimeout(() => m.invalidateSize(), 0);
    return () => { m.remove(); map.current = null; pin.current = null; };
    // eslint-disable-next-line react-hooks/exhaustive-deps
  }, []);

  useEffect(() => {                                    // typed numbers, a cleared form, or an edited record move or remove the pin
    const m = map.current; if (!m) return;
    if (latitude === "" && longitude === "") { pin.current?.remove(); pin.current = null; return; }
    if (shopLocationError(latitude, longitude)) return;
    const lat = Number(latitude), lng = Number(longitude), at = pin.current?.getLatLng();
    if (!at || Math.abs(at.lat - lat) > 1e-7 || Math.abs(at.lng - lng) > 1e-7) { put(lat, lng); if (!m.getBounds().contains([lat, lng])) m.setView([lat, lng], Math.max(m.getZoom(), 14)); }
    // eslint-disable-next-line react-hooks/exhaustive-deps
  }, [latitude, longitude]);

  const search = async () => {
    const q = (query || addressHint || "").trim();
    if (q.length < 3) { setMsg("Type an address, area or landmark to search."); return; }
    setBusy(true); setMsg(null); setHits(null);
    try {                                              // one request per click (never as-you-type): the public OpenStreetMap service allows about one request a second
      const r = await fetch(`https://nominatim.openstreetmap.org/search?format=jsonv2&limit=5&countrycodes=in&q=${encodeURIComponent(q)}`, { headers: { Accept: "application/json" } });
      if (!r.ok) throw new Error(String(r.status));
      const list = (await r.json()) as Hit[];
      if (!list.length) setMsg("No match found. Try a nearby landmark, or click the map to place the pin."); else setHits(list);
    } catch { setMsg("Address search is not available right now. You can still click the map to place the pin."); }
    finally { setBusy(false); }
  };
  const choose = (h: Hit) => { const lat = Number(h.lat), lng = Number(h.lon); put(lat, lng, PIN_ZOOM); cb.current(six(lat), six(lng)); setHits(null); };

  return (
    <div className="x-locpick">
      <div className="x-locsearch">
        <Field label="Find on map" placeholder={addressHint ? "Search the address above, or type another" : "Street, area or landmark"} value={query} onChange={e => setQuery(e.target.value)}
          onKeyDown={e => { if (e.key === "Enter") { e.preventDefault(); void search(); } }} help="Optional. Or click the map, or drag the pin, to mark the exact shop." />
        <Button type="button" variant="secondary" sm loading={busy} onClick={() => void search()}>Search</Button>
      </div>
      {msg && <div className="x-help" role="status">{msg}</div>}
      {hits && <ul className="x-lochits" aria-label="Search results">{hits.map(h => <li key={`${h.lat},${h.lon},${h.display_name}`}><button type="button" onClick={() => choose(h)}>{h.display_name}</button></li>)}</ul>}
      <div ref={el} className="x-map" role="application" aria-label="Map: click to place the shop pin" data-testid="location-map" />
      <div className="x-form-grid" style={{ marginTop: 12 }}>
        <Field label="Latitude" inputMode="decimal" placeholder="e.g. 13.082680" value={latitude} onChange={e => onChange(e.target.value.trim(), longitude)} error={bad?.startsWith("Latitude") || bad?.startsWith("Enter both") ? bad : undefined} />
        <Field label="Longitude" inputMode="decimal" placeholder="e.g. 80.270700" value={longitude} onChange={e => onChange(latitude, e.target.value.trim())} error={bad?.startsWith("Longitude") ? bad : undefined} />
      </div>
      <div style={{ marginTop: 8 }}><Button type="button" variant="ghost" sm onClick={() => { setHits(null); setMsg(null); onChange("", ""); }} disabled={!latitude && !longitude}>Clear location</Button></div>
    </div>
  );
}
