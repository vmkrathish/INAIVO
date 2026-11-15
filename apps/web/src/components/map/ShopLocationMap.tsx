import { useEffect, useRef } from "react";
import { L, makeMap, PIN_ZOOM, pinIcon } from "./leaflet-base.ts";

/** Read-only map of a saved shop location. The coordinates and a link to open them elsewhere are shown by the caller. */
export default function ShopLocationMap({ latitude, longitude, label }: { latitude: number; longitude: number; label: string }) {
  const el = useRef<HTMLDivElement>(null);
  useEffect(() => {
    if (!el.current) return;
    const m = makeMap(el.current, [latitude, longitude], PIN_ZOOM, true);
    L.marker([latitude, longitude], { icon: pinIcon(), title: label, interactive: false }).addTo(m);
    setTimeout(() => m.invalidateSize(), 0);
    return () => { m.remove(); };
  }, [latitude, longitude, label]);
  return <div ref={el} className="x-map" role="img" aria-label={`Map showing ${label}`} data-testid="shop-map" />;
}
