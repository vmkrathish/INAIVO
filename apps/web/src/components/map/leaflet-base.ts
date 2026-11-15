import L from "leaflet";
import "leaflet/dist/leaflet.css";

/** Shared Leaflet set-up for the shop-location map. Tiles and address search come from OpenStreetMap (see the limits noted in docs). Nothing here asks the browser for GPS. */
export const DEFAULT_CENTER: [number, number] = [11.1271, 78.6569];   // Tamil Nadu: where the pilot agency works. Used only to frame the map, never saved as a location.
export const DEFAULT_ZOOM = 7, PIN_ZOOM = 16;
export const TILES = "https://tile.openstreetmap.org/{z}/{x}/{y}.png";
export const ATTRIBUTION = '&copy; <a href="https://www.openstreetmap.org/copyright" target="_blank" rel="noopener noreferrer">OpenStreetMap</a> contributors';

/** A CSS pin (no image files, so nothing for the bundler to mis-resolve). */
export const pinIcon = () => L.divIcon({ className: "x-pin-wrap", html: '<span class="x-pin" aria-hidden="true"></span>', iconSize: [30, 40], iconAnchor: [15, 38] });

export function makeMap(el: HTMLElement, center: [number, number], zoom: number, interactive = true): L.Map {
  const map = L.map(el, { center, zoom, scrollWheelZoom: false, dragging: interactive, doubleClickZoom: interactive, boxZoom: interactive, keyboard: interactive, touchZoom: interactive, zoomControl: interactive, attributionControl: true });
  L.tileLayer(TILES, { maxZoom: 19, attribution: ATTRIBUTION }).addTo(map);
  return map;
}

/** Six decimal places is ~0.1 m: what the database stores. */
export const six = (n: number) => n.toFixed(6);
export { L };
