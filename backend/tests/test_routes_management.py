"""Routes management (migration 0021): admin creates/edits routes, stops, vehicle and salesman assignment; other roles see only what they should."""
import uuid

import pytest
from tests.conftest import osql
from tests.test_admin_features import H

API = "/api/v1"


def _vehicle(world):
    return osql("insert into vehicles (registration_number, vehicle_name) values (:r, 'Route van') returning id", r="RV-" + uuid.uuid4().hex[:6])[0][0]


def test_admin_creates_edits_and_deactivates_a_route(client, world):
    adm = H(client, world, "admin")
    veh = _vehicle(world)
    r = client.post(f"{API}/routes", headers=adm, json={"name": "North Salem", "code": "ns-01", "description": "Main road shops", "vehicleId": str(veh), "responsibleUserId": str(world.salesman)})
    assert r.status_code == 201, r.text
    route = r.json()
    assert route["code"] == "NS-01" and route["vehicleName"] == "Route van" and route["active"] is True and route["stops"] == []
    # no duplicates: same name (any case) or same code
    assert client.post(f"{API}/routes", headers=adm, json={"name": "north salem", "code": "OTHER"}).status_code == 409
    assert client.post(f"{API}/routes", headers=adm, json={"name": "Other", "code": "NS-01"}).status_code == 409
    assert client.post(f"{API}/routes", headers=adm, json={"name": "Bad", "code": "x y"}).status_code == 422
    assert client.post(f"{API}/routes", headers=adm, json={"name": "BadVeh", "code": "BV", "vehicleId": str(uuid.uuid4())}).status_code == 400
    up = client.patch(f"{API}/routes/{route['id']}", headers=adm, json={"description": "Edited", "active": False})
    assert up.status_code == 200 and up.json()["description"] == "Edited" and up.json()["active"] is False and up.json()["vehicleId"] == str(veh)   # untouched fields stay
    cleared = client.patch(f"{API}/routes/{route['id']}", headers=adm, json={"vehicleId": None}).json()
    assert cleared["vehicleId"] is None
    assert osql("select count(*) from audit_logs where action = 'route.created' and entity_id = :i", i=route["id"])[0][0] == 1


def test_stops_keep_their_order_and_reuse_customer_addresses(client, world):
    adm = H(client, world, "admin")
    rid = client.post(f"{API}/routes", headers=adm, json={"name": "Stops route", "code": "STP"}).json()["id"]
    body = {"stops": [{"name": "Bus stand", "area": "Town"}, {"name": "Shop one", "customerId": str(world.cust1)}, {"name": "Market"}]}
    d = client.put(f"{API}/routes/{rid}/stops", headers=adm, json=body).json()
    assert [s["name"] for s in d["stops"]] == ["Bus stand", "Shop one", "Market"] and [s["sequence"] for s in d["stops"]] == [1, 2, 3]
    assert d["stops"][1]["customerName"] and d["stops"][1]["address"]
    ids = [s["id"] for s in d["stops"]]
    # reorder (Market first) and drop "Bus stand": ids are kept, sequence renumbered, removed stop gone
    d2 = client.put(f"{API}/routes/{rid}/stops", headers=adm, json={"stops": [{"id": ids[2], "name": "Market"}, {"id": ids[1], "name": "Shop one", "customerId": str(world.cust1)}]}).json()
    assert [(s["id"], s["sequence"]) for s in d2["stops"]] == [(ids[2], 1), (ids[1], 2)]
    assert client.put(f"{API}/routes/{rid}/stops", headers=adm, json={"stops": [{"id": str(uuid.uuid4()), "name": "x"}]}).status_code == 400
    assert client.put(f"{API}/routes/{rid}/stops", headers=adm, json={"stops": [{"name": "x", "customerId": str(uuid.uuid4())}]}).status_code == 400


@pytest.mark.usefixtures("route_limits")
def test_salesman_assignment_uses_the_dated_assignment_history(client, world):
    adm = H(client, world, "admin")
    a = client.post(f"{API}/routes", headers=adm, json={"name": "Route A1", "code": "A1"}).json()["id"]
    b = client.post(f"{API}/routes", headers=adm, json={"name": "Route B1", "code": "B1"}).json()["id"]
    r = client.put(f"{API}/routes/{a}/salesman", headers=adm, json={"salesmanId": str(world.salesman)})
    assert r.status_code == 200 and [s["id"] for s in r.json()["salesmen"]] == [str(world.salesman)]
    sm = H(client, world, "salesman")
    assert [x["id"] for x in client.get(f"{API}/routes", headers=sm).json()] == [a]
    # moving him to B closes the A row (one current route at a time)
    client.put(f"{API}/routes/{b}/salesman", headers=adm, json={"salesmanId": str(world.salesman)})
    assert client.get(f"{API}/routes/{a}", headers=adm).json()["salesmen"] == []
    assert [x["id"] for x in client.get(f"{API}/routes", headers=sm).json()] == [b]
    assert client.delete(f"{API}/routes/{a}/salesman/{world.salesman}", headers=adm).status_code == 400   # not assigned to A any more
    assert client.delete(f"{API}/routes/{b}/salesman/{world.salesman}", headers=adm).status_code == 200
    assert client.get(f"{API}/routes", headers=sm).json() == []
    # a non-salesman cannot be assigned
    assert client.put(f"{API}/routes/{a}/salesman", headers=adm, json={"salesmanId": str(world.office)}).status_code == 400


@pytest.mark.usefixtures("route_limits")
def test_role_visibility_and_permissions(client, world):
    adm, off, sm, cu = (H(client, world, w) for w in ("admin", "office", "salesman", "cust_user1"))
    rid = client.post(f"{API}/routes", headers=adm, json={"name": "Perm route", "code": "PRM"}).json()["id"]
    client.put(f"{API}/routes/{rid}/stops", headers=adm, json={"stops": [{"name": "Stop X"}]})
    # office staff: view only
    assert client.get(f"{API}/routes", headers=off).status_code == 200 and client.get(f"{API}/routes/{rid}", headers=off).status_code == 200
    for method, url, body in (("post", f"{API}/routes", {"name": "Nope", "code": "NO"}), ("patch", f"{API}/routes/{rid}", {"active": False}),
                              ("put", f"{API}/routes/{rid}/stops", {"stops": []}), ("put", f"{API}/routes/{rid}/salesman", {"salesmanId": str(world.salesman)})):
        assert getattr(client, method)(url, headers=off, json=body).status_code == 403, url
        assert getattr(client, method)(url, headers=sm, json=body).status_code == 403, url
        assert getattr(client, method)(url, headers=cu, json=body).status_code == 403, url
    # salesman: only an assigned route and its stops; never someone else's route; no management data
    assert client.get(f"{API}/routes/{rid}", headers=sm).status_code == 403
    client.put(f"{API}/routes/{rid}/salesman", headers=adm, json={"salesmanId": str(world.salesman)})
    mine = client.get(f"{API}/routes/{rid}", headers=sm)
    assert mine.status_code == 200 and [s["name"] for s in mine.json()["stops"]] == ["Stop X"] and mine.json()["salesmen"] == [] and mine.json()["responsibleName"] is None
    # customers have no route access at all
    assert client.get(f"{API}/routes", headers=cu).status_code == 403 and client.get(f"{API}/routes/{rid}", headers=cu).status_code == 403


def test_existing_routes_get_codes_and_inserts_without_a_code_still_work(client, world):
    code = osql("insert into routes (route_name) values (:n) returning route_code", n="Legacy insert " + uuid.uuid4().hex[:5])[0][0]
    assert code.startswith("R") and len(code) >= 4
