"""Customer Requests workflow (recovered from PR #4, Customer Requests only: Bill Requests stay retired).

More shop details (alternate phone, district, state), edit while PENDING, return for correction and resubmit, filters and summary cards, atomic approval.
Rules kept from the release: only a salesman raises a request; the office and the administrator review, approve, reject and return it.
The new fields need the proposed migration 0059: without it (mirror mode) every request still works and the new features answer NEEDS_MIGRATION.
Disposable test database only; nothing here can reach Supabase (see tests/conftest.py)."""
import uuid

import pytest

from tests.conftest import MIRROR, PW_HASH, _phone, osql
from tests.test_phase2 import API, H
from tests.test_phase3 import second_salesman

needs_0059 = pytest.mark.skipif(MIRROR, reason="needs the proposed migration 0059 (not applied in the production-equivalent mirror)")


def new_shop(**over):
    s = uuid.uuid4().hex[:5]
    body = {"requestType": "NEW_CUSTOMER", "shopName": f"Fresh Mart {s}", "ownerName": f"Owner {s}", "phone": _phone(), "altPhone": _phone(), "address": "5 Temple Road",
            "city": "Salem", "district": "Salem", "state": "Tamil Nadu", "postalCode": "636007", "latitude": "11.664300", "longitude": "78.146000", "notes": "near the bus stand"}
    body.update(over)
    return body


def base_shop(**over):
    """The release's original shop details (no migration needed)."""
    body = new_shop(**over)
    for k in ("altPhone", "district", "state"):
        body.pop(k, None)
    return body


def route_of(world):
    return osql("select route_id from salesman_route_assignments where salesman_id = :s", s=world.salesman)[0][0]


def customers_with_phone(phone):
    return osql("select count(*) from customers where phone = :p", p=phone)[0][0]


# ---- works with or without 0059 ---------------------------------------------------------------------------------------------------------------------------------------

def test_the_base_shop_details_always_work_and_only_a_salesman_raises_a_request(client, world):
    body = base_shop(routeId=str(route_of(world)))
    r = client.post(f"{API}/customer-requests", headers=H(client, world, "salesman"), json=body)
    assert r.status_code == 201, r.text
    got = r.json()
    assert got["status"] == "PENDING" and got["shopName"] == body["shopName"] and got["editable"] in (True, False) and got["decidable"] is False
    row = osql("select latitude, longitude from customer_requests where id = :i", i=got["id"])[0]
    assert float(row[0]) == 11.6643 and float(row[1]) == 78.146
    for who in ("office", "admin", "cust_user1"):
        assert client.post(f"{API}/customer-requests", headers=H(client, world, who), json=base_shop()).status_code == 403, who
    assert client.get(f"{API}/customer-requests/{got['id']}", headers=H(client, world, "office")).json()["decidable"] is True


def test_required_fields_and_coordinates_are_validated_and_gps_is_optional(client, world):
    sm = H(client, world, "salesman")
    post = lambda **o: client.post(f"{API}/customer-requests", headers=sm, json=base_shop(**o))   # noqa: E731
    assert post(shopName="").status_code == 422 and post(phone="123").status_code == 422 and post(postalCode="12").status_code == 422
    assert post(latitude="91.0").status_code == 422 and post(longitude="181.0").status_code == 422
    assert post(longitude=None).status_code == 422                                      # one coordinate alone is refused
    ok = post(latitude=None, longitude=None)                                           # no GPS yet: allowed, completed later
    assert ok.status_code == 201 and ok.json()["latitude"] is None and ok.json()["longitude"] is None
    assert post(routeId=str(uuid.uuid4())).status_code == 400                          # the route must exist and be active
    inactive = osql("insert into routes (route_name, active) values (:n, false) returning id", n=f"Closed {uuid.uuid4().hex[:5]}")[0][0]
    assert post(routeId=str(inactive)).status_code == 400
    other_route = osql("insert into routes (route_name) values (:n) returning id", n=f"Elsewhere {uuid.uuid4().hex[:5]}")[0][0]
    assert post(routeId=str(other_route)).status_code == 201                           # every salesman works every active route


def test_a_request_decided_by_the_office_creates_one_customer_atomically(client, world):
    sm, off = H(client, world, "salesman"), H(client, world, "office")
    body = base_shop(routeId=str(route_of(world)))
    req = client.post(f"{API}/customer-requests", headers=sm, json=body).json()
    for who in ("salesman", "cust_user1"):
        assert client.post(f"{API}/customer-requests/{req['id']}/approve", headers=H(client, world, who), json={}).status_code == 403
    before = osql("select count(*) from customers")[0][0]
    ok = client.post(f"{API}/customer-requests/{req['id']}/approve", headers=off, json={"note": "welcome"})
    assert ok.status_code == 200, ok.text
    done = ok.json()
    assert done["status"] == "APPROVED" and done["customerId"] and done["createdCustomerId"] == done["customerId"]
    assert [e["event"] for e in done["events"]] == ["SUBMITTED", "APPROVED"]
    assert osql("select count(*) from customers")[0][0] == before + 1 and customers_with_phone(body["phone"]) == 1
    assert client.post(f"{API}/customer-requests/{req['id']}/approve", headers=off, json={}).status_code == 409          # repeated approval
    assert client.post(f"{API}/customer-requests/{req['id']}/reject", headers=off, json={"reason": "late"}).status_code == 409
    assert osql("select count(*) from customers")[0][0] == before + 1


def test_a_failed_approval_leaves_the_request_pending_and_creates_nothing(client, world):
    adm = H(client, world, "admin")
    body = base_shop(routeId=str(route_of(world)))
    req = client.post(f"{API}/customer-requests", headers=H(client, world, "salesman"), json=body).json()
    osql("insert into users (full_name, phone, password_hash, role, email) values ('Taken', :p, :h, 'CUSTOMER', :e)", p=body["phone"], h=PW_HASH, e=f"taken.{uuid.uuid4().hex[:6]}@example.com")
    before = osql("select count(*) from customers")[0][0]
    r = client.post(f"{API}/customer-requests/{req['id']}/approve", headers=adm, json={})
    assert r.status_code == 409 and r.json()["code"] == "ACCOUNT_EXISTS"
    assert osql("select status from customer_requests where id = :i", i=req["id"])[0][0] == "PENDING" and osql("select count(*) from customers")[0][0] == before
    assert osql("select count(*) from customer_request_events where request_id = :i", i=req["id"])[0][0] == 1                 # only SUBMITTED: no half-written history
    no_route = client.post(f"{API}/customer-requests", headers=H(client, world, "salesman"), json=base_shop()).json()
    assert client.post(f"{API}/customer-requests/{no_route['id']}/approve", headers=adm, json={}).json()["code"] == "ROUTE_REQUIRED"
    assert client.post(f"{API}/customer-requests/{no_route['id']}/approve", headers=adm, json={"routeId": str(uuid.uuid4())}).json()["code"] == "ROUTE_INVALID"


def test_a_rejected_request_stays_for_audit_and_creates_no_customer(client, world):
    adm = H(client, world, "admin")
    body = base_shop()
    req = client.post(f"{API}/customer-requests", headers=H(client, world, "salesman"), json=body).json()
    assert client.post(f"{API}/customer-requests/{req['id']}/reject", headers=adm, json={"reason": ""}).status_code == 422
    r = client.post(f"{API}/customer-requests/{req['id']}/reject", headers=adm, json={"reason": "Not a real shop"})
    assert r.status_code == 200 and r.json()["status"] == "REJECTED" and r.json()["reviewNote"] == "Not a real shop" and r.json()["customerId"] is None
    assert customers_with_phone(body["phone"]) == 0
    assert [e["event"] for e in r.json()["events"]] == ["SUBMITTED", "REJECTED"]


def test_filters_and_summary_cards_work_on_the_base_schema(client, world):
    sm, adm = H(client, world, "salesman"), H(client, world, "admin")
    route = str(route_of(world))
    other_id, other = second_salesman(client, world)
    a = client.post(f"{API}/customer-requests", headers=sm, json=base_shop(routeId=route, shopName="Zephyr Stores One")).json()
    b = client.post(f"{API}/customer-requests", headers=other, json=base_shop(shopName="Zephyr Stores Two")).json()
    ids = lambda q, h=adm: {x["id"] for x in client.get(f"{API}/customer-requests?search=Zephyr&{q}", headers=h).json()["items"]}   # noqa: E731
    assert ids("") == {a["id"], b["id"]} and ids("status=PENDING") == {a["id"], b["id"]}
    assert ids(f"routeId={route}") == {a["id"]} and ids(f"requestedBy={world.salesman}") == {a["id"]} and ids(f"requestedBy={other_id}") == {b["id"]}
    assert ids("dateFrom=2999-01-01") == set() and ids("dateTo=2000-01-01") == set() and ids("dateFrom=2000-01-01&dateTo=2999-01-01") == {a["id"], b["id"]}
    assert client.get(f"{API}/customer-requests?search=Zephyr&status=BOGUS", headers=adm).status_code == 422
    cards = client.get(f"{API}/customer-requests", headers=adm).json()
    assert cards["pending"] >= 2 and {"approved", "rejected", "returned"} <= set(cards)
    assert {x["id"] for x in client.get(f"{API}/customer-requests?search=Zephyr", headers=sm).json()["items"]} == {a["id"]}      # a salesman sees only his own


def test_the_requested_by_filter_lists_salesmen_by_name_to_reviewers_only(client, world):
    for who in ("office", "admin"):
        r = client.get(f"{API}/requests/salesmen", headers=H(client, world, who))
        assert r.status_code == 200 and any(x["id"] == str(world.salesman) for x in r.json()) and set(r.json()[0]) == {"id", "fullName"}, who
    for who in ("salesman", "cust_user1"):
        assert client.get(f"{API}/requests/salesmen", headers=H(client, world, who)).status_code == 403, who


# ---- without 0059 (production-equivalent mirror): nothing breaks, the new features say why --------------------------------------------------------------------------------

@pytest.mark.skipif(not MIRROR, reason="only meaningful where migration 0059 is NOT applied")
def test_without_0059_extra_details_edit_and_return_answer_needs_migration_and_nothing_is_lost(client, world):
    sm, adm = H(client, world, "salesman"), H(client, world, "admin")
    body = new_shop(shopName=f"Needs Migration {uuid.uuid4().hex[:6]}")
    r = client.post(f"{API}/customer-requests", headers=sm, json=body)          # alternate phone / district / state need the migration
    assert r.status_code == 409 and r.json()["code"] == "NEEDS_MIGRATION"
    assert osql("select count(*) from customer_requests where shop_name = :s", s=body["shopName"])[0][0] == 0   # nothing half-saved
    ok = client.post(f"{API}/customer-requests", headers=sm, json=base_shop()).json()
    assert ok["altPhone"] is None and ok["editable"] is False
    assert client.put(f"{API}/customer-requests/{ok['id']}", headers=sm, json=base_shop()).json()["code"] == "NEEDS_MIGRATION"
    assert client.post(f"{API}/customer-requests/{ok['id']}/return", headers=adm, json={"reason": "fix it"}).json()["code"] == "NEEDS_MIGRATION"
    assert osql("select status from customer_requests where id = :i", i=ok["id"])[0][0] == "PENDING"


# ---- with 0059 ---------------------------------------------------------------------------------------------------------------------------------------------------------------

@needs_0059
def test_every_shop_detail_and_the_gps_point_are_stored(client, world):
    body = new_shop(routeId=str(route_of(world)))
    r = client.post(f"{API}/customer-requests", headers=H(client, world, "salesman"), json=body)
    assert r.status_code == 201, r.text
    got = r.json()
    assert got["altPhone"] == body["altPhone"] and got["district"] == "Salem" and got["state"] == "Tamil Nadu"
    row = osql("select latitude, longitude, alt_phone, state, district from customer_requests where id = :i", i=got["id"])[0]
    assert float(row[0]) == 11.6643 and float(row[1]) == 78.146 and row[2] == body["altPhone"] and row[3] == "Tamil Nadu" and row[4] == "Salem"   # structured values, not text
    assert client.post(f"{API}/customer-requests", headers=H(client, world, "salesman"), json=new_shop(altPhone="12")).status_code == 422


@needs_0059
def test_approval_carries_the_state_to_the_new_customer(client, world):
    body = new_shop(routeId=str(route_of(world)))
    req = client.post(f"{API}/customer-requests", headers=H(client, world, "salesman"), json=body).json()
    done = client.post(f"{API}/customer-requests/{req['id']}/approve", headers=H(client, world, "admin"), json={}).json()
    c = osql("select shop_name, state, latitude, longitude, route_id, city from customers where id = :c", c=done["customerId"])[0]
    assert c[0] == body["shopName"] and c[1] == "Tamil Nadu" and float(c[2]) == 11.6643 and float(c[3]) == 78.146 and c[4] == route_of(world) and c[5] == "Salem"


@needs_0059
def test_edit_while_pending_return_for_correction_and_resubmit(client, world):
    sm, adm, off = H(client, world, "salesman"), H(client, world, "admin"), H(client, world, "office")
    other_id, other = second_salesman(client, world)
    body = new_shop()
    req = client.post(f"{API}/customer-requests", headers=sm, json=body).json()
    fixed = {**body, "ownerName": "Corrected Owner", "district": "Namakkal"}
    assert client.put(f"{API}/customer-requests/{req['id']}", headers=other, json=fixed).status_code == 404                   # somebody else's request looks like nothing
    assert client.put(f"{API}/customer-requests/{req['id']}", headers=off, json=fixed).status_code == 403                     # the office does not raise or edit requests
    e = client.put(f"{API}/customer-requests/{req['id']}", headers=sm, json=fixed)
    assert e.status_code == 200 and e.json()["ownerName"] == "Corrected Owner" and e.json()["district"] == "Namakkal" and e.json()["editable"] is True
    assert client.put(f"{API}/customer-requests/{req['id']}", headers=sm, json={**fixed, "requestType": "LOCATION_UPDATE", "customerId": str(world.cust1)}).status_code == 400
    for who in ("salesman", "cust_user1"):
        assert client.post(f"{API}/customer-requests/{req['id']}/return", headers=H(client, world, who), json={"reason": "no"}).status_code == 403
    assert client.post(f"{API}/customer-requests/{req['id']}/return", headers=off, json={"reason": ""}).status_code == 422
    assert client.post(f"{API}/customer-requests/{req['id']}/return", headers=adm, json={"reason": "Add the GPS point"}).status_code == 200
    got = client.get(f"{API}/customer-requests/{req['id']}", headers=sm).json()
    assert got["status"] == "RETURNED" and got["reviewNote"] == "Add the GPS point" and got["editable"] is True and got["decidable"] is False
    assert client.post(f"{API}/customer-requests/{req['id']}/approve", headers=adm, json={"routeId": str(route_of(world))}).status_code == 409   # a returned request cannot be approved
    assert customers_with_phone(body["phone"]) == 0
    back = client.put(f"{API}/customer-requests/{req['id']}", headers=sm, json={**fixed, "latitude": "11.700000", "longitude": "78.200000"})
    assert back.status_code == 200 and back.json()["status"] == "PENDING" and back.json()["reviewNote"] is None
    assert [x["event"] for x in back.json()["events"]] == ["SUBMITTED", "EDITED", "RETURNED", "RESUBMITTED"]                  # the full history is kept
    assert client.post(f"{API}/customer-requests/{req['id']}/approve", headers=adm, json={"routeId": str(route_of(world))}).status_code == 200
    assert client.put(f"{API}/customer-requests/{req['id']}", headers=sm, json=fixed).status_code == 409                       # a reviewed request is locked


@needs_0059
def test_returned_requests_are_filtered_and_counted(client, world):
    sm, adm = H(client, world, "salesman"), H(client, world, "admin")
    a = client.post(f"{API}/customer-requests", headers=sm, json=new_shop(shopName="Quokka Stores One")).json()
    b = client.post(f"{API}/customer-requests", headers=sm, json=new_shop(shopName="Quokka Stores Two")).json()
    client.post(f"{API}/customer-requests/{b['id']}/return", headers=adm, json={"reason": "fix"})
    ids = lambda q: {x["id"] for x in client.get(f"{API}/customer-requests?search=Quokka&{q}", headers=adm).json()["items"]}   # noqa: E731
    assert ids("status=PENDING") == {a["id"]} and ids("status=RETURNED") == {b["id"]}
    assert client.get(f"{API}/customer-requests", headers=adm).json()["returned"] >= 1


def test_name_check_warns_about_used_names_and_phones_and_suggests_the_next_number(client, world):
    sm = H(client, world, "salesman")
    name = f"Indian Bakes {uuid.uuid4().hex[:5]} x"
    look = lambda who=sm, **q: client.get(f"{API}/customers/name-check", headers=who, params=q)   # noqa: E731
    free = look(shopName=name).json()
    assert free["nameTaken"] is False and free["suggestion"] is None and free["matches"] == []
    body = base_shop(shopName=name)
    made = client.post(f"{API}/customer-requests", headers=sm, json=body)
    assert made.status_code == 201, made.text
    got = look(shopName=f"  {name.upper()} ").json()
    assert got["nameTaken"] is True and got["suggestion"].lower() == f"{name.lower()} 2" and got["matches"][0]["pending"] is True
    assert client.post(f"{API}/customer-requests", headers=sm, json=base_shop(shopName=f"{name} 2")).status_code == 201
    assert look(shopName=name).json()["suggestion"].lower() == f"{name.lower()} 3"
    assert look(phone=body["phone"]).json()["phoneTaken"] is True
    assert look(phone=body["phone"], requestId=made.json()["id"]).json()["phoneTaken"] is False   # its own request does not count
    assert look(H(client, world, "office"), phone=body["phone"]).status_code == 200
    assert look(H(client, world, "cust_user1"), shopName=name).status_code == 403

