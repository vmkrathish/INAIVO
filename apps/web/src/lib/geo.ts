import { z } from "zod";
import { api, ApiError } from "./api.ts";

/** Place search goes through the INAIVO server (OpenStreetMap, cached and rate-limited there). The browser never calls Nominatim itself. */
export const GeoHit = z.object({ label: z.string(), address: z.string().nullable(), latitude: z.number(), longitude: z.number() }).passthrough();
export type GeoHit = z.infer<typeof GeoHit>;

export interface GeoLookup {
  search(q: string): Promise<GeoHit[]>;
}

export const apiGeo: GeoLookup = {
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
export type DeviceLocator = () => Promise<{ latitude: number; longitude: number; accuracy?: number }>;
export const browserLocator: DeviceLocator = () => new Promise((resolve, reject) => {
  if (typeof navigator === "undefined" || !navigator.geolocation) { reject(new LocationFailure("unsupported")); return; }
  navigator.geolocation.getCurrentPosition(
    p => resolve({ latitude: p.coords.latitude, longitude: p.coords.longitude, accuracy: Number.isFinite(p.coords.accuracy) ? p.coords.accuracy : undefined }),
    e => reject(new LocationFailure(e.code === 1 ? "denied" : e.code === 3 ? "timeout" : "unavailable")),
    { enableHighAccuracy: true, timeout: 20000, maximumAge: 0 });
});

export function geoErrorMessage(e: unknown): string {
  if (e instanceof LocationFailure) return LOCATION_MESSAGES[e.problem];
  if (e instanceof ApiError && e.isNetwork) return "No connection to the server, so the place could not be searched. Click the map to place the pin.";
  if (e instanceof ApiError) return e.status >= 500 && e.code !== "GEOCODER_UNAVAILABLE" ? "The server had a problem. Click the map to place the pin." : e.message;
  return "No connection to the server, so the place could not be searched. Click the map to place the pin.";
}
