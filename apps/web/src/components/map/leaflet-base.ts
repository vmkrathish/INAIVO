import L from "leaflet";
import "leaflet/dist/leaflet.css";

/** Shared Leaflet set-up for the shop-location map. Tiles and address search come from OpenStreetMap (see the limits noted in docs). Nothing here asks the browser for GPS. */
export const DEFAULT_CENTER: [number, number] = [11.444814, 78.004414];   // Sankagiri, Salem District, Tamil Nadu. Only where the map first opens: it is never saved as a location and the map can move anywhere.
export const DEFAULT_ZOOM = 13, PIN_ZOOM = 16;
export const TILES = "https://tile.openstreetmap.org/{z}/{x}/{y}.png";
export const ATTRIBUTION = '&copy; <a href="https://www.openstreetmap.org/copyright" target="_blank" rel="noopener noreferrer">OpenStreetMap</a> contributors';

/** A CSS pin (no image files, so nothing for the bundler to mis-resolve). */
export const pinIcon = () => L.divIcon({ className: "x-pin-wrap", html: '<span class="x-pin" aria-hidden="true"></span>', iconSize: [30, 40], iconAnchor: [15, 38] });

export function makeMap(el: HTMLElement, center: [number, number], zoom: number, interactive = true): L.Map {
  const map = L.map(el, { center, zoom, scrollWheelZoom: false, dragging: interactive, doubleClickZoom: interactive, boxZoom: interactive, keyboard: interactive, touchZoom: interactive, zoomControl: interactive, attributionControl: true });
  L.tileLayer(TILES, { maxZoom: 19, attribution: ATTRIBUTION }).addTo(map);
  if (interactive) guardPinch(map.getContainer());
  return map;
}

/** A two-finger pinch that starts on the map zooms the map only, never the page. Leaflet handles the pinch itself; this stops the browser from also zooming
 *  the page (a second touch point on the map, and Safari's gesture events). Page zoom and scrolling anywhere outside the map are untouched. */
export function guardPinch(el: HTMLElement) {
  const stop = (e: Event) => { if (e.cancelable) e.preventDefault(); };
  const twoFingers = (e: TouchEvent) => { if (e.touches.length > 1) stop(e); };
  el.addEventListener("touchstart", twoFingers, { passive: false });
  el.addEventListener("touchmove", twoFingers, { passive: false });
  for (const g of ["gesturestart", "gesturechange", "gestureend"]) el.addEventListener(g, stop, { passive: false } as AddEventListenerOptions);
  el.style.touchAction = "none";   // one finger pans the map and two zoom it; the page does not scroll from a touch that starts on the map
}

/** Six decimal places is ~0.1 m: what the database stores. */
export const six = (n: number) => n.toFixed(6);
export { L };
