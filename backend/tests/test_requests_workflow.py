"""Customer Requests and Bill Requests workflow: roles, validation, GPS, edit / return / approve, atomic approval, on-behalf bill requests and idempotent posting.
Disposable test database only; nothing here can reach Supabase (see tests/conftest.py)."""
import uuid

from tests.conftest import PW_HASH, _phone, hdr, login, osql
from tests.test_phase2 import API, H, bill, key, load_vehicle, movements, stock_godown, unit
from tests.test_phase3 import second_salesman


def new_shop(**over):
    s = uuid.uuid4().hex[:5]
    body = {"requestType": "NEW_CUSTOMER", "shopName": f"Fresh Mart {s}", "ownerName": f"Owner {s}", "phone": _phone(), "altPhone": _phone(), "address": "5 Temple Road",
            "city": "Salem", "district": "Salem", "state": "Tamil Nadu", "postalCode": "636007", "latitude": "11.664300", "longitude": "78.146000", "notes": "near the bus stand"}
    body.update(over)
    return body


def route_of(world):
    return osql("select route_id from salesman_route_assignments where salesman_id = :s", s=world.salesman)[0][0]


def customers_with_phone(phone):
    return osql("select count(*) from customers where phone = :p", p=phone)[0][0]


# ---- Customer Requests -----------------------------------------------------------------------------------------------------------------------------------------------

def test_salesman_office_and_admin_can_submit_and_every_shop_detail_and_the_gps_point_are_stored(client, world):
    route = str(route_of(world))
    for who in ("salesman", "office", "admin"):
        body = new_shop(routeId=route)
        r = client.post(f"{API}/customer-requests", headers=H(client, world, who), json=body)
        assert r.status_code == 201, (who, r.text)
        got = r.json()
        assert got["status"] == "PENDING" and got["altPhone"] == body["altPhone"] and got["district"] == "Salem" and got["state"] == "Tamil Nadu"
        row = osql("select latitude, longitude, alt_phone, state, district from customer_requests where id = :i", i=got["id"])[0]
        assert float(row[0]) == 11.6643 and float(row[1]) == 78.146 and row[2] == body["altPhone"] and row[3] == "Tamil Nadu" and row[4] == "Salem"   # structured values, not text


def test_required_fields_and_coordinates_are_validated_and_gps_is_optional(client, world):
    sm = H(client, world, "salesman")
    post = lambda **o: client.post(f"{API}/customer-requests", headers=sm, json=new_shop(**o))   # noqa: E731
    assert post(shopName="").status_code == 422 and post(phone="123").status_code == 422 and post(postalCode="12").status_code == 422
    assert post(latitude="91.0").status_code == 422 and post(longitude="181.0").status_code == 422
    assert post(longitude=None).status_code == 422                                      # one coordinate alone is refused
    assert post(altPhone="12").status_code == 422
    ok = post(latitude=None, longitude=None)                                           # no GPS yet: allowed, completed later
    assert ok.status_code == 201 and ok.json()["latitude"] is None and ok.json()["longitude"] is None
    assert post(routeId=str(uuid.uuid4())).status_code == 400                          # the route must exist and be active
    inactive = osql("insert into routes (route_name, active) values (:n, false) returning id", n=f"Closed {uuid.uuid4().hex[:5]}")[0][0]
    assert post(routeId=str(inactive)).status_code == 400
    other_route = osql("insert into routes (route_name) values (:n) returning id", n=f"Elsewhere {uuid.uuid4().hex[:5]}")[0][0]
    assert post(routeId=str(other_route)).status_code == 403                           # a salesman cannot name a route he does not work
    assert client.post(f"{API}/customer-requests", headers=H(client, world, "office"), json=new_shop(routeId=str(other_route))).status_code == 201   # the office may


def test_only_an_administrator_approves_rejects_or_returns(client, world):
    req = client.post(f"{API}/customer-requests", headers=H(client, world, "salesman"), json=new_shop()).json()
    for who in ("salesman", "office", "cust_user1"):
        for act, body in (("approve", {"routeId": str(route_of(world))}), ("reject", {"reason": "no"}), ("return", {"reason": "fix it"})):
            assert client.post(f"{API}/customer-requests/{req['id']}/{act}", headers=H(client, world, who), json=body).status_code == 403, (who, act)
    assert osql("select status from customer_requests where id = :i", i=req["id"])[0][0] == "PENDING"
    seen = client.get(f"{API}/customer-requests/{req['id']}", headers=H(client, world, "office")).json()
    assert seen["decidable"] is False                                                   # the office sees it but is not offered the decision
    assert client.get(f"{API}/customer-requests/{req['id']}", headers=H(client, world, "admin")).json()["decidable"] is True


def test_approval_creates_exactly_one_customer_links_it_and_a_second_approval_creates_nothing(client, world):
    adm, sm = H(client, world, "admin"), H(client, world, "salesman")
    body = new_shop(routeId=str(route_of(world)))
    req = client.post(f"{API}/customer-requests", headers=sm, json=body).json()
    before = osql("select count(*) from customers")[0][0]
    ok = client.post(f"{API}/customer-requests/{req['id']}/approve", headers=adm, json={"note": "welcome"})
    assert ok.status_code == 200, ok.text
    done = ok.json()
    assert done["status"] == "APPROVED" and done["customerId"] and done["createdCustomerId"] == done["customerId"] and done["reviewedAt"]
    assert [e["event"] for e in done["events"]] == ["SUBMITTED", "APPROVED"]
    assert osql("select count(*) from customers")[0][0] == before + 1 and customers_with_phone(body["phone"]) == 1
    c = osql("select shop_name, state, latitude, longitude, route_id, city from customers where id = :c", c=done["customerId"])[0]
    assert c[0] == body["shopName"] and c[1] == "Tamil Nadu" and float(c[2]) == 11.6643 and float(c[3]) == 78.146 and c[4] == route_of(world) and c[5] == "Salem"
    assert client.post(f"{API}/customer-requests/{req['id']}/approve", headers=adm, json={}).status_code == 409          # repeated approval
    assert client.post(f"{API}/customer-requests/{req['id']}/reject", headers=adm, json={"reason": "late"}).status_code == 409
    assert osql("select count(*) from customers")[0][0] == before + 1 and customers_with_phone(body["phone"]) == 1


def test_a_failed_approval_leaves_the_request_pending_and_creates_nothing(client, world):
    adm = H(client, world, "admin")
    body = new_shop(routeId=str(route_of(world)))
    req = client.post(f"{API}/customer-requests", headers=H(client, world, "office"), json=body).json()
    osql("insert into users (full_name, phone, password_hash, role, email) values ('Taken', :p, :h, 'CUSTOMER', :e)", p=body["phone"], h=PW_HASH, e=f"taken.{uuid.uuid4().hex[:6]}@example.com")
    before = osql("select count(*) from customers")[0][0]
    r = client.post(f"{API}/customer-requests/{req['id']}/approve", headers=adm, json={})
    assert r.status_code == 409 and r.json()["code"] == "ACCOUNT_EXISTS"
    assert osql("select status from customer_requests where id = :i", i=req["id"])[0][0] == "PENDING" and osql("select count(*) from customers")[0][0] == before
    assert osql("select count(*) from customer_request_events where request_id = :i", i=req["id"])[0][0] == 1                 # only SUBMITTED: no half-written history
    no_route = client.post(f"{API}/customer-requests", headers=H(client, world, "salesman"), json=new_shop()).json()
    assert client.post(f"{API}/customer-requests/{no_route['id']}/approve", headers=adm, json={}).json()["code"] == "ROUTE_REQUIRED"
    assert client.post(f"{API}/customer-requests/{no_route['id']}/approve", headers=adm, json={"routeId": str(uuid.uuid4())}).json()["code"] == "ROUTE_INVALID"


def test_a_rejected_request_stays_for_audit_and_creates_no_customer(client, world):
    adm = H(client, world, "admin")
    body = new_shop()
    req = client.post(f"{API}/customer-requests", headers=H(client, world, "salesman"), json=body).json()
    assert client.post(f"{API}/customer-requests/{req['id']}/reject", headers=adm, json={"reason": ""}).status_code == 422
    r = client.post(f"{API}/customer-requests/{req['id']}/reject", headers=adm, json={"reason": "Not a real shop"})
    assert r.status_code == 200 and r.json()["status"] == "REJECTED" and r.json()["reviewNote"] == "Not a real shop" and r.json()["customerId"] is None
    assert customers_with_phone(body["phone"]) == 0
    assert [e["event"] for e in r.json()["events"]] == ["SUBMITTED", "REJECTED"]
    assert any(x["id"] == req["id"] for x in client.get(f"{API}/customer-requests?status=REJECTED", headers=adm).json()["items"])


def test_edit_while_pending_return_for_correction_and_resubmit(client, world):
    sm, adm, off = H(client, world, "salesman"), H(client, world, "admin"), H(client, world, "office")
    other_id, other = second_salesman(client, world)
    body = new_shop()
    req = client.post(f"{API}/customer-requests", headers=sm, json=body).json()
    fixed = {**body, "ownerName": "Corrected Owner", "district": "Namakkal"}
    assert client.put(f"{API}/customer-requests/{req['id']}", headers=other, json=fixed).status_code == 404                   # somebody else's request looks like nothing
    assert client.put(f"{API}/customer-requests/{req['id']}", headers=off, json=fixed).status_code == 404                     # the office does not edit a salesman's request
    e = client.put(f"{API}/customer-requests/{req['id']}", headers=sm, json=fixed)
    assert e.status_code == 200 and e.json()["ownerName"] == "Corrected Owner" and e.json()["district"] == "Namakkal" and e.json()["editable"] is True
    assert client.put(f"{API}/customer-requests/{req['id']}", headers=sm, json={**fixed, "requestType": "LOCATION_UPDATE", "customerId": str(world.cust1)}).status_code == 400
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


def test_filters_and_summary_cards(client, world):
    sm, adm, off = H(client, world, "salesman"), H(client, world, "admin"), H(client, world, "office")
    route = str(route_of(world))
    a = client.post(f"{API}/customer-requests", headers=sm, json=new_shop(routeId=route, shopName="Zephyr Stores One")).json()
    b = client.post(f"{API}/customer-requests", headers=off, json=new_shop(shopName="Zephyr Stores Two")).json()
    client.post(f"{API}/customer-requests/{b['id']}/return", headers=adm, json={"reason": "fix"})
    ids = lambda q, h=adm: {x["id"] for x in client.get(f"{API}/customer-requests?search=Zephyr&{q}", headers=h).json()["items"]}   # noqa: E731
    assert ids("") == {a["id"], b["id"]} and ids("status=PENDING") == {a["id"]} and ids("status=RETURNED") == {b["id"]}
    assert ids(f"routeId={route}") == {a["id"]} and ids(f"requestedBy={world.salesman}") == {a["id"]} and ids(f"requestedBy={world.office}") == {b["id"]}
    assert ids("dateFrom=2999-01-01") == set() and ids("dateTo=2000-01-01") == set() and ids("dateFrom=2000-01-01&dateTo=2999-01-01") == {a["id"], b["id"]}
    assert client.get(f"{API}/customer-requests?search=Zephyr&status=BOGUS", headers=adm).status_code == 422
    cards = client.get(f"{API}/customer-requests", headers=adm).json()
    assert cards["pending"] >= 1 and cards["returned"] >= 1 and {"approved", "rejected"} <= set(cards)
    mine = client.get(f"{API}/customer-requests?search=Zephyr", headers=sm).json()
    assert {x["id"] for x in mine["items"]} == {a["id"]}                                                                           # a salesman sees only his own


# ---- Bill Requests ---------------------------------------------------------------------------------------------------------------------------------------------------

def on_behalf(client, world, who="office", salesman=None, k=None, **over):
    body = {"customerId": str(world.cust1), "salesmanId": str(salesman or world.salesman),
            "items": [{"productId": str(world.product), "packagingOptionId": unit(world.product, "CASE"), "quantity": 1}], **over}
    return client.post(f"{API}/bill-requests", headers={**H(client, world, who), **({"Idempotency-Key": k} if k else {})}, json=body)


def test_office_raises_a_bill_request_on_behalf_of_a_salesman_and_it_goes_straight_to_review(client, world):
    stock_godown(client, world, 100)
    load_vehicle(client, world, 40)
    r = on_behalf(client, world, notes="regular order", deliveryNotes="Leave at the side door", requestedFor="2999-01-01")
    assert r.status_code == 201, r.text
    got = r.json()
    assert got["status"] == "SUBMITTED" and str(got["salesmanId"]) == str(world.salesman) and str(got["createdBy"]) == str(world.office) and got["createdByName"] == "Office User"
    assert got["deliveryNotes"] == "Leave at the side door" and got["requestedFor"] == "2999-01-01" and got["notes"] == "regular order"
    assert [e["event"] for e in got["events"]] == ["CREATED", "SUBMITTED"]
    mine = client.get(f"{API}/bill-requests/{got['id']}", headers=H(client, world, "salesman")).json()                         # the salesman sees what was raised for him
    assert mine["status"] == "SUBMITTED" and "pricing" not in mine and not any("unitPrice" in i or "lineTotal" in i for i in mine["items"])   # and never a price
    assert osql("select count(*) from stock_movements where reference_id = :r", r=got["id"])[0][0] == 0                       # nothing has moved


def test_on_behalf_rules(client, world):
    stock_godown(client, world, 100)
    load_vehicle(client, world, 40)
    assert on_behalf(client, world, salesman=None, **{}).status_code == 201
    no_sm = client.post(f"{API}/bill-requests", headers=H(client, world, "office"), json={"customerId": str(world.cust1), "items": [{"productId": str(world.product), "packagingOptionId": unit(world.product, "CASE"), "quantity": 1}]})
    assert no_sm.status_code == 400 and no_sm.json()["code"] == "SALESMAN_REQUIRED"
    assert on_behalf(client, world, salesman=world.admin).json()["code"] == "SALESMAN_INVALID"                                 # must be an active salesman
    off_route = on_behalf(client, world, customerId=str(world.cust2))                                                          # cust2 is on nobody's route
    assert off_route.status_code == 400 and off_route.json()["code"] == "CUSTOMER_NOT_ON_ROUTE"
    assert on_behalf(client, world, requestedFor="2000-01-01").json()["code"] == "DATE_IN_PAST"
    other_id, _ = second_salesman(client, world)
    assert client.post(f"{API}/bill-requests", headers=H(client, world, "salesman"), json={"customerId": str(world.cust1), "salesmanId": str(other_id),
                       "items": [{"productId": str(world.product), "packagingOptionId": unit(world.product, "CASE"), "quantity": 1}]}).status_code == 403   # a salesman raises for himself only
    assert on_behalf(client, world, who="admin").status_code == 403                                                            # the administrator reviews; creating is for salesman and office
    assert on_behalf(client, world, who="cust_user1").status_code == 403


def test_on_behalf_creation_is_idempotent(client, world):
    stock_godown(client, world, 100)
    load_vehicle(client, world, 40)
    k = key()
    a, b = on_behalf(client, world, k=k), on_behalf(client, world, k=k)
    assert a.status_code == 201 and b.status_code == 200 and a.json()["id"] == b.json()["id"]
    assert osql("select count(*) from bill_requests where id = :i", i=a.json()["id"])[0][0] == 1


def test_quantities_products_and_stock_are_validated(client, world):
    stock_godown(client, world, 100)
    load_vehicle(client, world, 40)
    line = lambda q, p=None: {"productId": str(p or world.product), "packagingOptionId": unit(world.product, "PIECE"), "quantity": q}   # noqa: E731
    assert bill(client, world, items=[line(0)]).status_code == 422 and bill(client, world, items=[line(-3)]).status_code == 422
    assert bill(client, world, items=[line(1), line(2)]).status_code == 422                                                    # the same product and unit twice
    assert client.post(f"{API}/bill-requests", headers=H(client, world, "salesman"), json={"customerId": str(world.cust1), "items": []}).status_code == 422
    assert bill(client, world, items=[line(1, uuid.uuid4())]).status_code in (400, 404, 422)
    assert bill(client, world, items=[line(5000)]).status_code == 409                                                          # more than the vehicle holds
    assert on_behalf(client, world, items=[line(5000)]).status_code == 409


def test_review_shows_stock_and_prices_to_the_office_and_never_to_the_salesman(client, world):
    stock_godown(client, world, 100)
    load_vehicle(client, world, 40)
    rid = on_behalf(client, world).json()["id"]
    off = client.get(f"{API}/bill-requests/{rid}", headers=H(client, world, "office")).json()
    assert off["stockOk"] is True and all(i["availablePieces"] >= i["pieces"] for i in off["items"])
    assert off["pricing"]["unpricedLines"] == 0 and float(off["pricing"]["total"]) > 0 and all(i["lineTotal"] for i in off["items"])
    sm = client.get(f"{API}/bill-requests/{rid}", headers=H(client, world, "salesman")).json()
    assert "pricing" not in sm and "stockOk" not in sm and not any("unitPrice" in i or "lineTotal" in i or "availablePieces" in i for i in sm["items"])


def test_office_and_admin_approve_once_and_posting_twice_makes_one_order_and_one_stock_movement(client, world):
    stock_godown(client, world, 100)
    load_vehicle(client, world, 40)
    for approver in ("office", "admin"):
        rid = on_behalf(client, world).json()["id"]
        assert client.post(f"{API}/bill-requests/{rid}/approve", headers=H(client, world, "salesman"), json={}).status_code == 403   # a salesman cannot approve
        assert client.post(f"{API}/bill-requests/{rid}/approve", headers=H(client, world, approver), json={"reason": "ok"}).status_code == 200
        assert client.post(f"{API}/bill-requests/{rid}/approve", headers=H(client, world, approver), json={}).status_code == 409   # a single approval is enough, and only once
        got = client.get(f"{API}/bill-requests/{rid}", headers=H(client, world, "office")).json()
        assert got["status"] == "APPROVED" and got["reviewedByName"] and got["reviewedAt"] and got["orderId"] is None            # approved: no order and no invoice yet
        p1 = client.post(f"{API}/bill-requests/{rid}/post", headers=H(client, world, approver))
        assert p1.status_code == 200 and p1.json()["status"] == "FULFILLED" and p1.json()["orderId"]
        p2 = client.post(f"{API}/bill-requests/{rid}/post", headers=H(client, world, approver))
        assert p2.status_code == 200 and p2.json()["orderId"] == p1.json()["orderId"]
        assert osql("select count(*) from orders where id = :o", o=p1.json()["orderId"])[0][0] == 1
        assert [m[1] for m in movements(p1.json()["orderId"])] == [-9]                                                           # the vehicle was deducted exactly once, by the first post
        assert osql("select count(*) from invoices where order_id = :o", o=p1.json()["orderId"])[0][0] == 0                       # approval and posting never issue an invoice by themselves
    before = osql("select count(*) from orders")[0][0]
    rid = on_behalf(client, world).json()["id"]
    rej = client.post(f"{API}/bill-requests/{rid}/reject", headers=H(client, world, "office"), json={"reason": ""})
    assert rej.status_code == 422
    assert client.post(f"{API}/bill-requests/{rid}/reject", headers=H(client, world, "office"), json={"reason": "Out of credit"}).status_code == 200
    assert client.post(f"{API}/bill-requests/{rid}/post", headers=H(client, world, "office")).status_code == 409                     # a rejected request never becomes an order
    assert osql("select count(*) from orders")[0][0] == before


def test_filters_summary_and_visibility(client, world):
    stock_godown(client, world, 100)
    load_vehicle(client, world, 40)
    rid = on_behalf(client, world).json()["id"]
    other_id, other = second_salesman(client, world)
    ids = lambda q, h: {x["id"] for x in client.get(f"{API}/bill-requests?{q}", headers=h).json()["items"]}   # noqa: E731
    off, sm = H(client, world, "office"), H(client, world, "salesman")
    assert rid in ids("status=SUBMITTED", off) and rid in ids("search=Test Shop One", off) and rid in ids(f"salesmanId={world.salesman}", off)
    assert rid not in ids("dateFrom=2999-01-01", off) and rid in ids("dateFrom=2000-01-01&dateTo=2999-01-01", off)
    assert rid in ids("", sm) and rid not in ids("", other)                                                                      # another salesman never sees it
    cards = client.get(f"{API}/bill-requests", headers=off).json()
    assert cards["submitted"] >= 1 and {"approved", "rejected", "fulfilled"} <= set(cards)
    assert client.get(f"{API}/bill-requests/{rid}", headers=other).status_code == 404
    assert client.get(f"{API}/bill-requests", headers=H(client, world, "cust_user1")).status_code == 403


def test_salesman_options_for_the_on_behalf_picker(client, world):
    got = client.get(f"{API}/requests/salesmen", headers=H(client, world, "office")).json()
    assert str(world.salesman) in {str(x["id"]) for x in got} and all("fullName" in x for x in got)
    mine = client.get(f"{API}/requests/salesmen", headers=H(client, world, "salesman")).json()
    assert [str(x["id"]) for x in mine] == [str(world.salesman)]                                                                # a salesman is offered only himself
    assert client.get(f"{API}/requests/salesmen", headers=H(client, world, "cust_user1")).status_code == 403
