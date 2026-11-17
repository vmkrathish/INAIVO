import { z } from "zod";
import { api, ApiError } from "./api.ts";

/** Address lookups go through the INAIVO server (OpenStreetMap, cached and rate-limited there). The browser never calls Nominatim itself. */
const Components = z.object({ town_or_city: z.string().nullable(), locality: z.string().nullable(), postcode: z.string().nullable() }).passthrough();
export const GeoAddress = z.object({ found: z.boolean(), complete: z.boolean(), address: z.string().nullable(), components: Components.nullable() }).passthrough();
export type GeoAddress = z.infer<typeof GeoAddress>;
export const GeoHit = z.object({ label: z.string(), address: z.string().nullable(), latitude: z.number(), longitude: z.number() }).passthrough();
export type GeoHit = z.infer<typeof GeoHit>;

export interface GeoLookup {
  reverse(lat: number, lng: number): Promise<GeoAddress>;
  search(q: string): Promise<GeoHit[]>;
}

export const apiGeo: GeoLookup = {
  reverse: (lat, lng) => api(`/geo/reverse?lat=${lat}&lng=${lng}`, {}, GeoAddress),
  search: async q => (await api(`/geo/search?q=${encodeURIComponent(q)}`, {}, z.object({ results: z.array(GeoHit) }))).results,
};

export type LocationProblem = "unsupported" | "denied" | "unavailable" | "timeout";
export class LocationFailure extends Error { constructor(readonly problem: LocationProblem) { super(problem); } }

export const LOCATION_MESSAGES: Record<LocationProblem, string> = {
  unsupported: "This browser cannot give a location. Click the map to place the pin.",
  denied: "Location permission was blocked. Allow location for this site in the browser, or click the map to place the pin.",
  unavailable: "The device location is not available right now (GPS may be off). Click the map to place the pin.",
  timeout: "Could not get a GPS fix in time. Try again, or click the map to place the pin.",
};

/** The device position, requested ONLY when this is called (the Use current location button). Replaceable in tests. */
export type DeviceLocator = () => Promise<{ latitude: number; longitude: number }>;
export const browserLocator: DeviceLocator = () => new Promise((resolve, reject) => {
  if (typeof navigator === "undefined" || !navigator.geolocation) { reject(new LocationFailure("unsupported")); return; }
  navigator.geolocation.getCurrentPosition(
    p => resolve({ latitude: p.coords.latitude, longitude: p.coords.longitude }),
    e => reject(new LocationFailure(e.code === 1 ? "denied" : e.code === 3 ? "timeout" : "unavailable")),
    { enableHighAccuracy: true, timeout: 20000, maximumAge: 0 });
});

/**
 * Keeps the Address field and the map position consistent.
 *  - Choosing a location (begin) starts a new lookup ticket and clears the "edited" mark: the address from the map replaces the text.
 *  - Typing in the Address field (userEdited) marks it edited, so a lookup still on its way cannot overwrite what the person just typed.
 *  - A response is only accepted if it belongs to the newest ticket (an older pin's slow answer is dropped) and nobody edited meanwhile.
 */
export class AddressSync {
  private ticket = 0; private edited = false;
  begin(): number { this.edited = false; return ++this.ticket; }
  userEdited(): void { this.edited = true; }
  accept(t: number): boolean { return t === this.ticket && !this.edited; }
  get latest(): number { return this.ticket; }
}

export function geoErrorMessage(e: unknown): string {
  if (e instanceof LocationFailure) return LOCATION_MESSAGES[e.problem];
  if (e instanceof ApiError && e.isNetwork) return "No connection to the server, so the address could not be looked up. Enter it by hand.";
  if (e instanceof ApiError) return e.status >= 500 && e.code !== "GEOCODER_UNAVAILABLE" ? "The server had a problem. Enter the address by hand." : e.message;
  return "No connection to the server, so the address could not be looked up. Enter it by hand.";
}
