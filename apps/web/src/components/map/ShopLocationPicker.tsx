import { useEffect, useRef, useState } from "react";
import type { Map as LMap, Marker } from "leaflet";
import { shopLocationError } from "@inaivo/contracts";
import { Button, Field } from "../ui.tsx";
import { apiGeo, browserLocator, geoErrorMessage, type DeviceLocator, type GeoHit, type GeoLookup } from "../../lib/geo.ts";
import { DEFAULT_CENTER, DEFAULT_ZOOM, L, makeMap, PIN_ZOOM, pinIcon, six } from "./leaflet-base.ts";

interface Props {
  latitude: string; longitude: string;
  /** Used to pre-fill the address search from the shop's address fields. */
  addressHint?: string;
  onChange: (latitude: string, longitude: string) => void;
  geo?: GeoLookup; locate?: DeviceLocator;
}

/** Optional shop location: use the current location (only when the button is clicked), click the map, drag the pin, search a place, or type the numbers.
 *  The pin and the coordinates are INDEPENDENT of the customer's address: nothing here reads a position back into the address, and there is no reverse geocoding. */
export default function ShopLocationPicker({ latitude, longitude, addressHint, onChange, geo = apiGeo, locate = browserLocator }: Props) {
  const el = useRef<HTMLDivElement>(null), map = useRef<LMap | null>(null), pin = useRef<Marker | null>(null), cb = useRef(onChange);
  cb.current = onChange;
  const [query, setQuery] = useState(""), [hits, setHits] = useState<GeoHit[] | null>(null), [busy, setBusy] = useState(false), [msg, setMsg] = useState<string | null>(null);
  const [locating, setLocating] = useState(false), [accuracy, setAccuracy] = useState<number | null>(null);   // metres, known only for a GPS fix; cleared when the pin is moved by hand

  const choosePoint = (lat: number, lng: number, zoom?: number) => { setAccuracy(null); put(lat, lng, zoom); cb.current(six(lat), six(lng)); };

  const useCurrent = async () => {
    setLocating(true); setMsg(null); setHits(null);
    try {
      const p = await locate();                        // the browser's permission prompt appears here, on the click, and nowhere else
      choosePoint(p.latitude, p.longitude, PIN_ZOOM);
      if (typeof p.accuracy === "number") setAccuracy(Math.round(p.accuracy));
      setMsg("Pin placed at your current location. Drag it to adjust.");
    } catch (e) { setMsg(geoErrorMessage(e)); }
    finally { setLocating(false); }
  };
  const bad = shopLocationError(latitude, longitude);

  const put = (lat: number, lng: number, zoom?: number) => {
    const m = map.current; if (!m) return;
    if (!pin.current) {
      pin.current = L.marker([lat, lng], { draggable: true, icon: pinIcon(), keyboard: true, title: "Shop location. Drag to move." }).addTo(m);
      pin.current.on("dragend", () => { setAccuracy(null); const p = pin.current!.getLatLng(); cb.current(six(p.lat), six(p.lng)); });
    } else pin.current.setLatLng([lat, lng]);
    if (zoom) m.setView([lat, lng], zoom);
  };

  useEffect(() => {                                    // create the map once
    if (!el.current || map.current) return;
    const lat = Number(latitude), lng = Number(longitude), has = latitude !== "" && longitude !== "" && !shopLocationError(latitude, longitude);
    const m = map.current = makeMap(el.current, has ? [lat, lng] : DEFAULT_CENTER, has ? PIN_ZOOM : DEFAULT_ZOOM);
    if (has) put(lat, lng);
    m.on("click", e => { setAccuracy(null); put(e.latlng.lat, e.latlng.lng); cb.current(six(e.latlng.lat), six(e.latlng.lng)); });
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
    try {                                              // one request per click (never as-you-type); the INAIVO server talks to OpenStreetMap, caches and rate-limits
      const list = await geo.search(q);
      if (!list.length) setMsg("No match found. Try a nearby landmark, or click the map to place the pin."); else setHits(list);
    } catch (e) { setMsg(`Address search failed: ${geoErrorMessage(e)} You can still click the map to place the pin.`); }
    finally { setBusy(false); }
  };
  const choose = (h: GeoHit) => { choosePoint(h.latitude, h.longitude, PIN_ZOOM); setHits(null); };

  return (
    <div className="x-locpick">
      <div className="x-locsearch">
        <Field label="Find on map" placeholder={addressHint ? "Search the address above, or type another" : "Street, area or landmark"} value={query} onChange={e => setQuery(e.target.value)}
          onKeyDown={e => { if (e.key === "Enter") { e.preventDefault(); void search(); } }} help="Optional. Or click the map, or drag the pin, to mark the exact shop." />
        <Button type="button" variant="secondary" sm loading={busy} onClick={() => void search()}>Search</Button>
      </div>
      <div style={{ display: "flex", gap: 8, flexWrap: "wrap", alignItems: "center", margin: "8px 0" }}>
        <Button type="button" variant="secondary" sm loading={locating} onClick={() => void useCurrent()} data-testid="use-current-location">Use current location</Button>
      </div>
      {msg && <div className="x-help" role="status">{msg}</div>}
      {hits && <ul className="x-lochits" aria-label="Search results">{hits.map(h => <li key={`${h.latitude},${h.longitude},${h.label}`}><button type="button" onClick={() => choose(h)}>{h.label}</button></li>)}</ul>}
      <div ref={el} className="x-map" role="application" aria-label="Map: click to place the shop pin" data-testid="location-map" />
      <div className="x-form-grid" style={{ marginTop: 12 }}>
        <Field label="Latitude" inputMode="decimal" placeholder="e.g. 13.082680" value={latitude} onChange={e => onChange(e.target.value.trim(), longitude)} error={bad?.startsWith("Latitude") || bad?.startsWith("Enter both") ? bad : undefined} />
        <Field label="Longitude" inputMode="decimal" placeholder="e.g. 80.270700" value={longitude} onChange={e => onChange(latitude, e.target.value.trim())} error={bad?.startsWith("Longitude") ? bad : undefined} />
      </div>
      {accuracy != null && <div className="muted small" data-testid="gps-accuracy" style={{ marginTop: 8 }}>GPS accuracy: about ±{accuracy} m{accuracy > 100 ? ". That is rough; move the pin onto the shop door if you can." : "."}</div>}
      <div style={{ marginTop: 8 }}><Button type="button" variant="ghost" sm onClick={() => { setHits(null); setMsg(null); setAccuracy(null); onChange("", ""); }} disabled={!latitude && !longitude}>Clear location</Button></div>
    </div>
  );
}
