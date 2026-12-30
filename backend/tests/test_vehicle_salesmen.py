"""Many salesmen per vehicle and per-vehicle history (V1). Local disposable database only."""
import uuid

from tests.conftest import PW_HASH, _phone, osql
from tests.test_dispatch import create, setup  # noqa: F401  (setup is a fixture)
from tests.test_dispatch import ids as dispatch_ids
from tests.test_invoices import agency  # noqa: F401  (fixture)
from tests.test_inventory import API, H, bal, stocked
from tests.test_inventory import load as load_vehicle


def salesman(client, world):
    """A second, third... active salesman with his own sign-in."""
    name = f"extra{uuid.uuid4().hex[:6]}"
    uid, phone = osql("insert into users (full_name, phone, password_hash, role) values (:n, :p, :h, 'SALESMAN') returning id, phone", n=name, p=_phone(), h=PW_HASH)[0]
    world.users[name] = phone
    return name, uid


def new_vehicle(client, world):
    r = client.post(f"{API}/vehicles", headers=H(client, world, "admin"), json={"registrationNumber": f"TN {uuid.uuid4().hex[:8]}", "vehicleName": "Second van"})
    assert r.status_code == 201, r.text
    return r.json()["id"]


def put(client, world, vehicle, ids, who="admin"):
    return client.put(f"{API}/vehicles/{vehicle}/salesmen", headers=H(client, world, who), json={"salesmanIds": [str(i) for i in ids]})


def ids(body):
    return {x["id"] for x in body["salesmen"]}


def history(client, world, vehicle, who, **params):
    return client.get(f"{API}/vehicles/{vehicle}/history", headers=H(client, world, who), params=params)


def test_three_salesmen_share_a_vehicle_and_one_salesman_has_two(client, world):
    (_, a), (_, b) = salesman(client, world), salesman(client, world)
    r = put(client, world, world.vehicle, [world.salesman, a, b])
    assert r.status_code == 200 and ids(r.json()) == {str(world.salesman), str(a), str(b)}, r.text
    second = new_vehicle(client, world)
    assert put(client, world, second, [world.salesman]).status_code == 200
    mine = client.get(f"{API}/my-vehicles", headers=H(client, world, "salesman")).json()
    assert {v["id"] for v in mine} == {str(world.vehicle), second}
    assert client.get(f"{API}/my-stock", headers=H(client, world, "salesman"), params={"vehicleId": second}).json()["vehicle"]["id"] == second
    rows = [v for v in client.get(f"{API}/vehicles", headers=H(client, world, "admin")).json() if v["id"] == str(world.vehicle)]
    assert len(rows) == 1   # one card per vehicle, never one per salesman


def test_removing_one_keeps_the_others_their_periods_and_all_history(client, world):
    name, a = salesman(client, world)
    put(client, world, world.vehicle, [world.salesman, a])
    before = osql("select id, assigned_from from vehicle_assignments where vehicle_id = :v and salesman_id = :s", v=world.vehicle, s=world.salesman)
    stocked(client, world, 100)
    assert load_vehicle(client, world, "admin", pieces_cases=2, loose=1).status_code == 201
    r = client.delete(f"{API}/vehicles/{world.vehicle}/salesmen/{a}", headers=H(client, world, "admin"))
    assert r.status_code == 200 and ids(r.json()) == {str(world.salesman)}
    assert osql("select id, assigned_from from vehicle_assignments where vehicle_id = :v and salesman_id = :s", v=world.vehicle, s=world.salesman) == before
    assert osql("select count(*) from vehicle_assignments where vehicle_id = :v and salesman_id = :s", v=world.vehicle, s=a)[0][0] == 1   # ended, not deleted
    assert osql("select count(*) from vehicle_loads where vehicle_id = :v", v=world.vehicle)[0][0] == 1 and bal(world.vloc, world.product) == 19
    assert history(client, world, world.vehicle, name).status_code == 403
    assert history(client, world, world.vehicle, "salesman").status_code == 200


def test_every_assigned_salesman_sees_the_same_history_once_and_others_are_refused(client, world):
    name, a = salesman(client, world)
    stranger, _ = salesman(client, world)
    put(client, world, world.vehicle, [world.salesman, a])
    stocked(client, world, 100)
    assert load_vehicle(client, world, "admin", pieces_cases=2, loose=1).status_code == 201
    assert load_vehicle(client, world, "admin", pieces_cases=0, loose=4, direction="UNLOAD").status_code == 201
    first, other, staff = (history(client, world, world.vehicle, who) for who in ("salesman", name, "office"))
    assert first.status_code == other.status_code == staff.status_code == 200, first.text
    assert first.json()["days"] == other.json()["days"] == staff.json()["days"]
    day = first.json()["days"][0]
    assert [x["direction"] for x in day["loads"]] == ["LOAD", "UNLOAD"]
    s = day["summary"]
    assert (s["openingPieces"], s["loadedPieces"], s["unloadedPieces"], s["soldPieces"], s["closingPieces"]) == (0, 19, 4, 0, 15)
    assert history(client, world, world.vehicle, stranger).status_code == 403
    quiet = history(client, world, world.vehicle, "salesman", **{"from": "2020-01-01", "to": "2020-01-01"}).json()["days"]
    assert len(quiet) == 1 and quiet[0]["loads"] == [] and quiet[0]["summary"]["closingPieces"] == 0
    assert history(client, world, world.vehicle, "salesman", **{"from": "2020-01-01", "to": "2020-03-01"}).status_code in (400, 422)


def test_only_administrators_change_assignments_and_duplicates_are_refused(client, world):
    _, a = salesman(client, world)
    assert put(client, world, world.vehicle, [a], who="office").status_code == 403
    assert put(client, world, world.vehicle, [a], who="salesman").status_code == 403
    assert put(client, world, world.vehicle, [world.office]).status_code == 400
    r = put(client, world, world.vehicle, [a, a])
    assert r.status_code == 200 and len(r.json()["salesmen"]) == 1


def test_two_shops_bills_on_one_dispatch_appear_once_each_under_that_vehicle(client, world, setup):
    s = setup
    name, a = salesman(client, world)
    stranger, _ = salesman(client, world)
    assert put(client, world, world.vehicle, [world.salesman, a]).status_code == 200
    ambiguous = create(client, world, dispatch_ids(s, "A", "B"), world.vehicle, key="several-men-key1")
    assert ambiguous.status_code == 400 and ambiguous.json()["code"] == "SALESMAN_REQUIRED", ambiguous.text
    made = create(client, world, dispatch_ids(s, "A", "B"), world.vehicle, key="several-men-key2", salesmanId=str(a))
    assert made.status_code == 201, made.text
    mine = history(client, world, world.vehicle, "salesman")
    theirs = history(client, world, world.vehicle, name)
    assert mine.status_code == theirs.status_code == 200, mine.text
    assert mine.json()["days"] == theirs.json()["days"]
    day = mine.json()["days"][0]
    assert sorted(b["shop"] for b in day["bills"]) == ["Alpha Stores", "Beta Stores"]
    assert day["orders"] == []   # a billed order is listed with its bill only, never twice
    summary = day["summary"]
    assert summary["soldPieces"] is None and summary["closingPieces"] is None          # not available, not zero
    assert summary["complimentaryPieces"] == 24
    assert summary["dispatchBilledPieces"] == sum(i["pieces"] for b in day["bills"] for i in b["items"] if not i["complimentary"])
    assert "amount" not in mine.text.lower() and "price" not in mine.text.lower()
    assert history(client, world, world.vehicle, stranger).status_code == 403
    old = history(client, world, world.vehicle, "salesman", **{"from": "2020-01-01", "to": "2020-01-01"}).json()["days"]
    assert old[0]["bills"] == []
    other = history(client, world, new_vehicle(client, world), "office")
    assert other.status_code == 200 and other.json()["days"] == []


def test_my_movement_history_opens_and_follows_the_chosen_vehicle(client, world):
    second = new_vehicle(client, world)
    assert put(client, world, second, [world.salesman]).status_code == 200
    stocked(client, world, 100)
    assert load_vehicle(client, world, "admin", pieces_cases=2, loose=1).status_code == 201
    def moves(who="salesman", **params):
        return client.get(f"{API}/my-stock/movements", headers=H(client, world, who), params=params)
    first = moves(vehicleId=str(world.vehicle))
    assert first.status_code == 200 and first.json()["total"] == 1, first.text
    assert moves(vehicleId=second).json()["total"] == 0
    assert moves().status_code == 200
    stranger, _ = salesman(client, world)
    assert moves(stranger).json() == {"items": [], "total": 0}
    assert moves(stranger, vehicleId=str(world.vehicle)).status_code == 403
