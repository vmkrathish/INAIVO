"""Address search and reverse geocoding through OpenStreetMap Nominatim, called ONLY from the server (the apps never contact Nominatim directly).

Nominatim usage policy, followed here: an identifying User-Agent (set GEOCODER_CONTACT on Render to add a contact address or URL), at most one request per
second across the whole server (a lock plus a monotonic clock), results cached (coordinates rounded to ~1 m for reverse, normalised text for search) so a
repeated pin or query never reaches Nominatim twice, and no bulk or autocomplete use (the apps debounce and only search on request).
Nothing is invented: only components OpenStreetMap returned are used.
"""
import os
import threading
import time
from collections import OrderedDict

import httpx

from app.core.errors import AppError

NOMINATIM = "https://nominatim.openstreetmap.org"
MIN_INTERVAL = 1.05          # seconds between upstream calls (policy: max 1 per second)
CACHE_SECONDS = 24 * 3600
CACHE_MAX = 512
TIMEOUT = 8.0

_lock = threading.Lock()
_last_call = 0.0
_cache: "OrderedDict[tuple, tuple[float, object]]" = OrderedDict()


def user_agent() -> str:
    contact = os.environ.get("GEOCODER_CONTACT", "").strip()
    return "INAIVO-DistributionManagement/1.0" + (f" ({contact})" if contact else "")


def _cached(key: tuple):
    hit = _cache.get(key)
    if hit and time.monotonic() - hit[0] < CACHE_SECONDS:
        _cache.move_to_end(key)
        return hit[1]
    _cache.pop(key, None)
    return None


def _store(key: tuple, value) -> None:
    _cache[key] = (time.monotonic(), value)
    while len(_cache) > CACHE_MAX:
        _cache.popitem(last=False)


def _fetch(path: str, params: dict) -> object:
    """One upstream call, serialised and spaced. Isolated so tests can replace it."""
    global _last_call
    with _lock:
        wait = MIN_INTERVAL - (time.monotonic() - _last_call)
        if wait > 0:
            time.sleep(wait)
        try:
            r = httpx.get(f"{NOMINATIM}{path}", params=params, headers={"User-Agent": user_agent(), "Accept-Language": "en"}, timeout=TIMEOUT)
        except httpx.HTTPError:
            raise AppError(502, "GEOCODER_UNAVAILABLE", "The address service is not reachable right now. Enter the address by hand.")
        finally:
            _last_call = time.monotonic()
    if r.status_code == 429:
        raise AppError(429, "GEOCODER_BUSY", "The address service is busy. Try again in a moment, or enter the address by hand.")
    if r.status_code >= 400:
        raise AppError(502, "GEOCODER_UNAVAILABLE", "The address service could not answer. Enter the address by hand.")
    try:
        return r.json()
    except ValueError:
        raise AppError(502, "GEOCODER_UNAVAILABLE", "The address service returned an unreadable answer. Enter the address by hand.")


_LOCALITY = ("suburb", "neighbourhood", "quarter", "city_district", "hamlet")
_TOWN = ("city", "town", "village", "municipality")


def _first(a: dict, keys) -> str | None:
    for k in keys:
        v = a.get(k)
        if isinstance(v, str) and v.strip():
            return v.strip()
    return None


def components_of(hit: dict) -> dict:
    """The verified parts of an address, exactly as OpenStreetMap returned them. Anything it did not return stays None."""
    a = hit.get("address") or {}
    poi = None
    if hit.get("name") and hit.get("category") not in ("place", "boundary", "highway"):
        poi = str(hit["name"]).strip() or None
    building = _first(a, ("house_name", "building"))
    return {
        "landmark": poi or building,
        "house_number": _first(a, ("house_number",)),
        "road": _first(a, ("road", "pedestrian", "footway", "path")),
        "locality": _first(a, _LOCALITY),
        "town_or_city": _first(a, _TOWN),
        "district": _first(a, ("state_district", "county")),
        "state": _first(a, ("state",)),
        "postcode": _first(a, ("postcode",)),
        "country": _first(a, ("country",)),
    }


def format_address(c: dict) -> str:
    street = " ".join(x for x in (c["house_number"], c["road"]) if x)
    parts = [c["landmark"], street or None, c["locality"], c["town_or_city"], c["district"], c["state"], c["postcode"], c["country"]]
    out: list[str] = []
    for p in parts:
        if p and p not in out:
            out.append(p)
    return ", ".join(out)


def _check(lat: float, lng: float) -> None:
    if not (-90 <= lat <= 90 and -180 <= lng <= 180):
        raise AppError(422, "INVALID_COORDINATES", "Latitude must be between -90 and 90 and longitude between -180 and 180")


def reverse(lat: float, lng: float) -> dict:
    _check(lat, lng)
    key = ("r", round(lat, 5), round(lng, 5))
    hit = _cached(key)
    if hit is not None:
        return {**hit, "cached": True}
    data = _fetch("/reverse", {"format": "jsonv2", "lat": f"{lat:.6f}", "lon": f"{lng:.6f}", "zoom": 18, "addressdetails": 1, "namedetails": 0})
    if not isinstance(data, dict) or data.get("error") or not data.get("address"):
        out = {"found": False, "address": None, "components": None, "latitude": lat, "longitude": lng, "complete": False}
    else:
        comp = components_of(data)
        text = format_address(comp)
        out = {"found": bool(text), "address": text or None, "components": comp, "latitude": lat, "longitude": lng,
               "complete": bool(comp["road"] and (comp["town_or_city"] or comp["locality"]) and comp["state"] and comp["postcode"])}
    _store(key, out)
    return {**out, "cached": False}


def search(q: str) -> list[dict]:
    q = " ".join(q.split())
    if len(q) < 3:
        raise AppError(422, "QUERY_TOO_SHORT", "Type at least 3 characters to search.")
    key = ("s", q.lower())
    hit = _cached(key)
    if hit is not None:
        return hit  # type: ignore[return-value]
    data = _fetch("/search", {"format": "jsonv2", "limit": 6, "countrycodes": "in", "addressdetails": 1, "q": q})
    out = []
    for h in data if isinstance(data, list) else []:
        try:
            lat, lng = float(h["lat"]), float(h["lon"])
        except (KeyError, TypeError, ValueError):
            continue
        comp = components_of(h)
        out.append({"label": h.get("display_name") or format_address(comp), "address": format_address(comp) or h.get("display_name"), "latitude": lat, "longitude": lng, "components": comp})
    _store(key, out)
    return out
