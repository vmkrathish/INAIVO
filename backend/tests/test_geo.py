"""Server-side OpenStreetMap lookups (reverse geocoding + address search), and a four-role check that the distributor cost never leaves the API for non-admins."""
import pytest

from app.core.errors import AppError
from app.services import geo
from tests.test_admin_features import H, body
from tests.test_pricing_edit import _product

REVERSE_HIT = {"name": "Sri Murugan Stores", "category": "shop", "address": {"house_number": "12", "road": "Salem Main Road", "suburb": "Gandhi Nagar", "town": "Kallakurichi",
               "state_district": "Kallakurichi", "state": "Tamil Nadu", "postcode": "606202", "country": "India", "country_code": "in"}}


@pytest.fixture(autouse=True)
def _fresh_geo(monkeypatch):
    geo._cache.clear()
    calls = []
    monkeypatch.setattr(geo, "_fetch", lambda path, params: (calls.append((path, params)), FAKE[path])[1])
    FAKE.clear()
    FAKE["calls"] = calls
    yield calls


FAKE: dict = {}


def test_reverse_returns_only_verified_components_and_formats_the_address(client, world, _fresh_geo):
    FAKE["/reverse"] = REVERSE_HIT
    r = client.get("/api/v1/geo/reverse", params={"lat": 11.7401, "lng": 78.9594}, headers=H(client, world, "office"))
    assert r.status_code == 200, r.text
    j = r.json()
    assert j["address"] == "Sri Murugan Stores, 12 Salem Main Road, Gandhi Nagar, Kallakurichi, Tamil Nadu, 606202, India" and j["complete"] is True and j["cached"] is False
    assert j["components"]["landmark"] == "Sri Murugan Stores" and j["components"]["postcode"] == "606202"


def test_missing_parts_are_left_empty_never_invented(client, world, _fresh_geo):
    FAKE["/reverse"] = {"category": "highway", "name": "NH 79", "address": {"road": "NH 79", "state": "Tamil Nadu", "country": "India"}}
    j = client.get("/api/v1/geo/reverse", params={"lat": 11.5, "lng": 78.9}, headers=H(client, world, "admin")).json()
    assert j["components"]["landmark"] is None and j["components"]["postcode"] is None and j["components"]["town_or_city"] is None and j["complete"] is False
    assert j["address"] == "NH 79, Tamil Nadu, India"


def test_nothing_found_is_reported_not_faked(client, world, _fresh_geo):
    FAKE["/reverse"] = {"error": "Unable to geocode"}
    j = client.get("/api/v1/geo/reverse", params={"lat": 0.1, "lng": 0.1}, headers=H(client, world, "admin")).json()
    assert j["found"] is False and j["address"] is None


def test_a_repeated_pin_is_served_from_the_cache_and_search_is_cached_too(client, world, _fresh_geo):
    FAKE["/reverse"] = REVERSE_HIT
    FAKE["/search"] = [{"lat": "11.74", "lon": "78.96", "display_name": "Kallakurichi, Tamil Nadu, India", "address": {"town": "Kallakurichi", "state": "Tamil Nadu", "country": "India"}}, {"lat": "x", "lon": "y"}]
    h = H(client, world, "admin")
    client.get("/api/v1/geo/reverse", params={"lat": 11.7401, "lng": 78.9594}, headers=h)
    again = client.get("/api/v1/geo/reverse", params={"lat": 11.740101, "lng": 78.959399}, headers=h).json()   # within ~1 m: the same cache key
    assert again["cached"] is True
    s1 = client.get("/api/v1/geo/search", params={"q": "Kallakurichi"}, headers=h).json()["results"]
    client.get("/api/v1/geo/search", params={"q": "  kallakurichi "}, headers=h)
    assert len(s1) == 1 and s1[0]["latitude"] == 11.74 and s1[0]["longitude"] == 78.96   # the malformed hit is skipped
    assert [c[0] for c in _fresh_geo] == ["/reverse", "/search"]


def test_input_is_validated_and_authentication_is_required(client, world):
    h = H(client, world, "admin")
    assert client.get("/api/v1/geo/reverse", params={"lat": 91, "lng": 0}, headers=h).status_code == 422
    assert client.get("/api/v1/geo/search", params={"q": "ab"}, headers=h).status_code == 422
    assert client.get("/api/v1/geo/reverse", params={"lat": 11, "lng": 78}).status_code == 401


def test_an_upstream_failure_becomes_a_clear_error(client, world, monkeypatch):
    def boom(path, params):
        raise AppError(502, "GEOCODER_UNAVAILABLE", "The address service is not reachable right now. Enter the address by hand.")
    monkeypatch.setattr(geo, "_fetch", boom)
    r = client.get("/api/v1/geo/reverse", params={"lat": 11.0, "lng": 78.0}, headers=H(client, world, "admin"))
    assert r.status_code == 502 and "by hand" in r.text


def test_the_upstream_user_agent_identifies_the_application(monkeypatch):
    assert geo.user_agent().startswith("INAIVO-DistributionManagement/")
    monkeypatch.setenv("GEOCODER_CONTACT", "https://example.org/contact")
    assert geo.user_agent().endswith("(https://example.org/contact)")


def _leaks(node):
    if isinstance(node, dict):
        return any((k == "distributorCasePrice" and v is not None) or _leaks(v) for k, v in node.items())
    if isinstance(node, list):
        return any(_leaks(x) for x in node)
    return False


def test_distributor_cost_is_never_in_a_non_admin_response_anywhere(client, world):
    """Every product endpoint that carries prices, for the roles that must not see the purchase cost: no non-null distributorCasePrice at any depth."""
    p = _product(client, world, approveNow=True)
    for who in ("office", "salesman", "cust_user1"):
        h = H(client, world, who)
        for url in (f"/api/v1/products/{p['id']}", "/api/v1/products", f"/api/v1/products/{p['id']}/prices", "/api/v1/products/pending-prices", "/api/v1/admin/pending-prices"):
            r = client.get(url, headers=h)
            if r.status_code == 200:
                assert not _leaks(r.json()), (who, url)
    assert client.get(f"/api/v1/products/{p['id']}", headers=H(client, world, "admin")).json()["distributorCasePrice"] == "300.00"
    assert any(_leaks(client.get("/api/v1/products", headers=H(client, world, "admin")).json()) for _ in (0,))   # the check itself can detect a leak
