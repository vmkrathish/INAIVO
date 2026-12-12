"""Role permissions and request workflows (Phase 3): office staff see customers only, a salesman never sees a price and works through requests, the agency card is
read-only for everyone but the administrator, and a bill request is locked once submitted. Disposable test database only."""
import uuid

from tests.conftest import PW_HASH, _phone, app_conn, hdr, login, osql, run
from tests.test_phase2 import API, H, INV, bal, bill, key, load_vehicle, movements, stock_godown, unit

PROFILE = {"legalName": "Test Agency Pvt Ltd", "displayName": "Test Agency", "gstin": "33AAAAA0000A1Z5", "addressLine1": "12 Market Road", "addressLine2": "Near Bus Stand",
           "city": "Salem", "district": "Salem", "state": "Tamil Nadu", "postalCode": "636001", "phone": "9000000000", "email": "agency@example.com", "invoicePrefix": "SRS",
           "ownerName": "Test Owner"}

# What a salesman may be told about money: the approved retailer selling price (per case, and per ordering unit on the sale screens). Nothing else.
SALESMAN_MAY_SEE = {"retailerCasePrice", "unitPrice"}
PRICE_KEYS = {"pieceMrp", "caseMrp", "retailerCasePrice", "pendingPrice", "unitPrice", "lineTotal", "grandTotal", "subtotal", "hsnCode", "taxRate", "amount", "creditLimit"}


def keys_in(value, found=None):
    found = set() if found is None else found
    if isinstance(value, dict):
        for k, v in value.items():
            found.add(k)
            keys_in(v, found)
    elif isinstance(value, list):
        for v in value:
            keys_in(v, found)
    return found


def second_salesman(client, world):
    uid = osql("insert into users (full_name, phone, password_hash, role, email) values ('Other Sales', :p, :h, 'SALESMAN', :e) returning id", p=_phone(), h=PW_HASH,
               e=f"other.{uuid.uuid4().hex[:6]}@example.com")[0][0]
    phone = osql("select phone from users where id = :i", i=uid)[0][0]
    route = osql("select route_id from salesman_route_assignments where salesman_id = :s", s=world.salesman)[0][0]
    osql("insert into salesman_route_assignments (salesman_id, route_id, effective_from) values (:s, :r, current_date - 30)", s=uid, r=route)
    return uid, hdr(login(client, phone)["accessToken"])


# ---- office staff: customers only -----------------------------------------------------------------------------------------------------------------------------------

def test_office_staff_see_customers_only_through_the_users_api(client, world):
    off = H(client, world, "office")
    r = client.get(f"{API}/users", headers=off)
    assert r.status_code == 200 and r.json()["items"] and {u["role"] for u in r.json()["items"]} == {"CUSTOMER"}
    assert {k: v for k, v in r.json()["countsByRole"].items() if k != "CUSTOMER"} == {"ADMIN": 0, "OFFICE_STAFF": 0, "SALESMAN": 0}   # no head-count of staff either
    for role in ("ADMIN", "OFFICE_STAFF", "SALESMAN"):
        assert client.get(f"{API}/users?role={role}", headers=off).status_code == 403
    assert client.get(f"{API}/users/{world.admin}", headers=off).status_code == 404                 # a staff account looks like nothing at all
    assert client.get(f"{API}/users/{world.salesman}", headers=off).status_code == 404
    assert client.get(f"{API}/users/{world.cust_user1}", headers=off).status_code == 200
    assert client.post(f"{API}/users", headers=off, json={"fullName": "X", "phone": _phone(), "password": "Passw0rd!x1", "role": "SALESMAN"}).status_code == 403
    assert client.patch(f"{API}/users/{world.salesman}", headers=off, json={"fullName": "Y"}).status_code == 403
    assert client.post(f"{API}/users/{world.cust_user1}/reset-password", headers=off, json={"newPassword": "Passw0rd!x1"}).status_code == 403
    for role in ("ADMIN", "OFFICE_STAFF", "SALESMAN", "CUSTOMER"):                                    # the administrator keeps everything
        got = client.get(f"{API}/users?role={role}", headers=H(client, world, "admin")).json()
        assert got["items"] and {u["role"] for u in got["items"]} == {role}


# ---- agency card ---------------------------------------------------------------------------------------------------------------------------------------------------------

def test_agency_card_is_read_only_identity_for_everyone_but_the_administrator(client, world):
    adm = H(client, world, "admin")
    assert client.put(f"{API}/agency/profile", headers=adm, json=PROFILE).status_code == 200
    full = client.get(f"{API}/agency/profile", headers=adm).json()
    assert full["invoicePrefix"] == "SRS" and "taxEnabled" not in full
    for who in ("office", "salesman", "cust_user1"):
        card = client.get(f"{API}/agency/profile", headers=H(client, world, who)).json()
        assert set(card) <= {"displayName", "legalName", "ownerName", "gstin", "upiId", "upiPayeeName", "phone", "email", "addressBlock", "logoFileId"}, card   # the UPI id is public payment information
        assert card["displayName"] == "Test Agency"
        if who == "office":   # office staff keep the read-only identity card; salesmen and customers get only the header name/logo and the public UPI details
            assert card["ownerName"] == "Test Owner" and card["gstin"] == "33AAAAA0000A1Z5"
            assert card["addressBlock"] == "12 Market Road, Near Bus Stand, Salem, Tamil Nadu - 636001, India"
        else:
            assert all(card.get(k) is None for k in ("ownerName", "legalName", "gstin", "phone", "email", "addressBlock")), card
        assert client.put(f"{API}/agency/profile", headers=H(client, world, who), json=PROFILE).status_code == 403
        assert client.put(f"{API}/agency/logo", headers=H(client, world, who), json={"fileId": str(uuid.uuid4())}).status_code == 403


# ---- salesman: no user management, no product management, only the approved retailer selling price ------------------------------------------------------------------------------------------------

def test_salesman_cannot_manage_users_products_or_see_prices_other_than_the_retailer_price(client, world):
    sm = H(client, world, "salesman")
    assert client.post(f"{API}/users", headers=sm, json={"fullName": "X", "phone": _phone(), "password": "Passw0rd!x1", "role": "SALESMAN"}).status_code == 403
    assert client.post(f"{API}/users", headers=sm, json={"fullName": "X", "phone": _phone(), "password": "Passw0rd!x1", "role": "CUSTOMER", "shopName": "S", "ownerName": "O",
                                                         "address": "A", "city": "C", "postalCode": "600001"}).status_code == 403
    assert client.patch(f"{API}/users/{world.cust_user1}", headers=sm, json={"latitude": "11.1", "longitude": "77.1"}).status_code == 403   # no direct edit of the official record
    assert client.get(f"{API}/users?role=SALESMAN", headers=sm).status_code == 403
    assert client.get(f"{API}/users/{world.admin}", headers=sm).status_code in (403, 404)
    cust = client.get(f"{API}/users", headers=sm).json()
    assert {u["role"] for u in cust["items"]} <= {"CUSTOMER"}
    assert client.post(f"{API}/products", headers=sm, json={}).status_code == 403
    assert client.post(f"{API}/products/{world.product}/prices", headers=sm, json={"pieceMrp": 10}).status_code == 403
    assert client.patch(f"{API}/products/{world.product}", headers=sm, json={"name": "x"}).status_code == 403
    for path in ("categories", "brands", "manufacturers"):
        assert client.post(f"{API}/{path}", headers=sm, json={"name": "Z" + uuid.uuid4().hex[:5]}).status_code in (403, 404, 405)
    assert client.get(f"{API}/products/{world.product}/prices", headers=sm).status_code == 403

    listing = client.get(f"{API}/products", headers=sm)
    assert listing.status_code == 200 and listing.json()
    assert not (keys_in(listing.json()) & (PRICE_KEYS - SALESMAN_MAY_SEE)), keys_in(listing.json()) & (PRICE_KEYS - SALESMAN_MAY_SEE)
    one = client.get(f"{API}/products/{world.product}", headers=sm).json()
    assert {"name", "category", "brand", "manufacturer"} <= set(one) and not (set(one) & (PRICE_KEYS - SALESMAN_MAY_SEE))
    # the same product carries MRP for staff and customers; the salesman's view has the retailer price but no MRP
    assert "retailerCasePrice" in client.get(f"{API}/products/{world.product}", headers=H(client, world, "office")).json()
    assert "retailerCasePrice" in client.get(f"{API}/products/{world.product}", headers=H(client, world, "cust_user1")).json()
    units = client.get(f"{API}/products/{world.product}/order-units", headers=sm).json()
    assert not (keys_in(units) & (PRICE_KEYS - SALESMAN_MAY_SEE))
    cat = client.get(f"{API}/orders/catalogue", headers=sm).json()
    assert not (keys_in(cat) & (PRICE_KEYS - SALESMAN_MAY_SEE))


# ---- customer requests ---------------------------------------------------------------------------------------------------------------------------------------------------

NEW = {"requestType": "NEW_CUSTOMER", "shopName": "Lakshmi Stores", "ownerName": "Lakshmi", "phone": "9876543210", "address": "4 Temple St", "city": "Salem", "postalCode": "636002"}


def test_new_customer_request_changes_nothing_until_approved(client, world):
    sm, off = H(client, world, "salesman"), H(client, world, "office")
    phone = _phone()
    before = osql("select count(*) from customers")[0][0]
    r = client.post(f"{API}/customer-requests", headers=sm, json={**NEW, "phone": phone, "shopName": "Lakshmi " + phone})
    assert r.status_code == 201, r.text
    req = r.json()
    assert req["status"] == "PENDING" and req["requestedByName"] == "Sales User" and req["requestedAt"] and [e["event"] for e in req["events"]] == ["SUBMITTED"]
    assert osql("select count(*) from customers")[0][0] == before and osql("select count(*) from users where phone = :p", p=phone)[0][0] == 0   # nothing official yet

    dup = client.post(f"{API}/customer-requests", headers=sm, json={**NEW, "phone": phone, "shopName": "Other Name"})
    assert dup.status_code == 409 and dup.json()["code"] == "DUPLICATE_REQUEST"                                                   # one open request per number
    taken = client.post(f"{API}/customer-requests", headers=sm, json={**NEW, "phone": world_phone(world, "cust_user1"), "shopName": "Whatever"})
    assert taken.status_code == 409 and taken.json()["code"] == "DUPLICATE_CUSTOMER"                                              # that number is already a customer
    same_shop = client.post(f"{API}/customer-requests", headers=sm, json={**NEW, "phone": _phone(), "shopName": "Test Shop One", "postalCode": "600001"})
    assert same_shop.status_code == 409 and same_shop.json()["code"] == "DUPLICATE_CUSTOMER"

    assert client.get(f"{API}/customer-requests/{req['id']}", headers=off).status_code == 200                                   # reviewers see it
    assert any(x["id"] == req["id"] for x in client.get(f"{API}/customer-requests?status=PENDING", headers=off).json()["items"])
    assert client.post(f"{API}/customer-requests/{req['id']}/approve", headers=sm, json={"temporaryPassword": "Temp#Pass123"}).status_code == 403   # a salesman cannot approve
    assert client.post(f"{API}/customer-requests/{req['id']}/reject", headers=sm, json={"reason": "no"}).status_code == 403

    adm = H(client, world, "admin")
    assert client.post(f"{API}/customer-requests/{req['id']}/approve", headers=off, json={"temporaryPassword": "Temp#Pass123"}).status_code == 403   # office staff cannot approve: only an administrator
    assert client.post(f"{API}/customer-requests/{req['id']}/reject", headers=off, json={"reason": "no"}).status_code == 403
    assert client.post(f"{API}/customer-requests/{req['id']}/return", headers=off, json={"reason": "no"}).status_code == 403
    no_route = client.post(f"{API}/customer-requests/{req['id']}/approve", headers=adm, json={"temporaryPassword": "Temp#Pass123"})
    assert no_route.status_code == 400 and no_route.json()["code"] == "ROUTE_REQUIRED"
    route = osql("select route_id from salesman_route_assignments where salesman_id = :s", s=world.salesman)[0][0]
    ok = client.post(f"{API}/customer-requests/{req['id']}/approve", headers=adm, json={"temporaryPassword": "Temp#Pass123", "routeId": str(route)})
    assert ok.status_code == 200, ok.text
    done = ok.json()
    assert done["status"] == "APPROVED" and done["reviewedByName"] and done["customerId"] and [e["event"] for e in done["events"]] == ["SUBMITTED", "APPROVED"]
    assert osql("select count(*) from customers where id = :c", c=done["customerId"])[0][0] == 1
    assert client.post(f"{API}/customer-requests/{req['id']}/approve", headers=adm, json={"temporaryPassword": "Temp#Pass123", "routeId": str(route)}).status_code == 409   # only once
    mine = client.get(f"{API}/customer-requests", headers=sm).json()                                                               # the salesman sees his own status
    assert [x["status"] for x in mine["items"] if x["id"] == req["id"]] == ["APPROVED"]


def world_phone(world, who):
    return world.users[who]


def test_rejected_requests_leave_existing_data_untouched_and_location_updates_are_reviewed(client, world):
    sm, off, adm = H(client, world, "salesman"), H(client, world, "office"), H(client, world, "admin")
    cust = osql("select latitude, longitude from customers where id = :c", c=world.cust1)[0]
    r = client.post(f"{API}/customer-requests", headers=sm, json={"requestType": "LOCATION_UPDATE", "customerId": str(world.cust1), "latitude": "11.664300", "longitude": "78.146000"})
    assert r.status_code == 201, r.text
    rid = r.json()["id"]
    assert osql("select latitude, longitude from customers where id = :c", c=world.cust1)[0] == cust                                  # pending: the customer is unchanged
    assert client.post(f"{API}/customer-requests", headers=sm, json={"requestType": "LOCATION_UPDATE", "customerId": str(world.cust1), "latitude": "11.7", "longitude": "78.2"}).status_code == 409
    other = client.post(f"{API}/customer-requests", headers=sm, json={"requestType": "LOCATION_UPDATE", "customerId": str(world.cust2), "latitude": "11.7", "longitude": "78.2"})
    assert other.status_code in (403, 404)                                                                                              # not his customer
    assert client.post(f"{API}/customer-requests/{rid}/reject", headers=off, json={"reason": "Wrong shop"}).status_code == 403          # office cannot reject either
    assert client.post(f"{API}/customer-requests/{rid}/reject", headers=adm, json={"reason": ""}).status_code == 422                     # a reason is required
    rej = client.post(f"{API}/customer-requests/{rid}/reject", headers=adm, json={"reason": "Wrong shop"})
    assert rej.status_code == 200 and rej.json()["status"] == "REJECTED" and rej.json()["reviewNote"] == "Wrong shop"
    assert osql("select latitude, longitude from customers where id = :c", c=world.cust1)[0] == cust                                  # rejection preserves the record
    r2 = client.post(f"{API}/customer-requests", headers=sm, json={"requestType": "LOCATION_UPDATE", "customerId": str(world.cust1), "latitude": "11.664300", "longitude": "78.146000"})
    assert r2.status_code == 201                                                                                                        # a rejected request can be raised again
    ok = client.post(f"{API}/customer-requests/{r2.json()['id']}/approve", headers=H(client, world, "admin"), json={})
    assert ok.status_code == 200 and ok.json()["status"] == "APPROVED"
    lat, lng = osql("select latitude, longitude from customers where id = :c", c=world.cust1)[0]
    assert float(lat) == 11.6643 and float(lng) == 78.146                                                                               # only now does the record change
    log = osql("select event from customer_request_events where request_id = :r order by created_at", r=rid)
    assert [e[0] for e in log] == ["SUBMITTED", "REJECTED"]


# ---- bill requests: ownership, draft-only editing, no stock movement before posting ----------------------------------------------------------------------------------

def test_bill_request_is_editable_only_while_draft_and_only_by_its_creator(client, world):
    stock_godown(client, world, 100)
    load_vehicle(client, world, 40)
    sm, off = H(client, world, "salesman"), H(client, world, "office")
    r = bill(client, world)
    assert r.status_code == 201
    rid = r.json()["id"]
    case = unit(world.product, "CASE")
    edit = {"customerId": str(world.cust1), "items": [{"productId": str(world.product), "packagingOptionId": case, "quantity": 2}], "notes": "edited"}
    assert client.put(f"{API}/bill-requests/{rid}", headers=sm, json=edit).status_code == 200
    got = client.get(f"{API}/bill-requests/{rid}", headers=sm).json()
    assert got["status"] == "DRAFT" and got["pieces"] == 18 and got["notes"] == "edited" and not (keys_in(got) & (PRICE_KEYS - SALESMAN_MAY_SEE))

    other_id, other = second_salesman(client, world)
    assert client.get(f"{API}/bill-requests/{rid}", headers=other).status_code == 404                                                   # another salesman sees nothing
    assert client.put(f"{API}/bill-requests/{rid}", headers=other, json=edit).status_code == 404
    assert client.post(f"{API}/bill-requests/{rid}/submit", headers=other).status_code == 404
    assert client.post(f"{API}/bill-requests/{rid}/cancel", headers=other, json={}).status_code == 404
    assert rid not in [x["id"] for x in client.get(f"{API}/bill-requests", headers=other).json()["items"]]
    assert client.put(f"{API}/bill-requests/{rid}", headers=off, json=edit).status_code == 404                                           # office can raise requests but never edits somebody else's draft
    assert rid not in [x["id"] for x in client.get(f"{API}/bill-requests", headers=off).json()["items"]]                                  # a private draft is not in the review queue

    assert client.post(f"{API}/bill-requests/{rid}/approve", headers=off, json={}).status_code == 404                                    # nothing to approve before submit
    assert client.post(f"{API}/bill-requests/{rid}/submit", headers=sm).status_code == 200
    locked = client.put(f"{API}/bill-requests/{rid}", headers=sm, json=edit)
    assert locked.status_code == 409 and locked.json()["code"] == "REQUEST_LOCKED"
    assert client.post(f"{API}/bill-requests/{rid}/submit", headers=sm).status_code == 409
    assert client.post(f"{API}/bill-requests/{rid}/cancel", headers=sm, json={}).status_code == 409                                       # the salesman cannot withdraw it once submitted
    assert bal(world.vloc, world.product) == 40 and bal(world.godown, world.product) == 60                                                # a request moved nothing
    assert client.post(f"{API}/bill-requests/{rid}/post", headers=off).status_code == 409                                                 # approval comes first
    assert client.post(f"{API}/bill-requests/{rid}/approve", headers=sm, json={}).status_code == 403
    assert client.post(f"{API}/bill-requests/{rid}/post", headers=sm).status_code == 403

    # the database refuses the same changes even when the API is bypassed
    with app_conn(user_id=world.salesman, role="SALESMAN", commit=True) as c:
        try:
            run(c, "delete from bill_request_items where request_id = :r", r=rid)
            raise AssertionError("a locked request's items must not be deletable")
        except Exception as e:  # noqa: BLE001
            assert "locked" in str(e) or "row-level" in str(e) or "55000" in str(e)
    assert osql("select count(*) from bill_request_items where request_id = :r", r=rid)[0][0] == 1

    # the authorised correction path: the office cancels, the salesman raises a corrected request
    assert client.post(f"{API}/bill-requests/{rid}/cancel", headers=off, json={"reason": "Wrong quantity"}).status_code == 200
    fix = client.post(f"{API}/bill-requests", headers=sm, json={**edit, "correctsRequestId": rid})
    assert fix.status_code == 201 and fix.json()["correctsRequestId"] == rid and fix.json()["status"] == "DRAFT"
    assert client.post(f"{API}/bill-requests", headers=sm, json={**edit, "correctsRequestId": fix.json()["id"]}).status_code == 409        # only cancelled / rejected ones are corrected
    events = [e["event"] for e in client.get(f"{API}/bill-requests/{rid}", headers=sm).json()["events"]]
    assert events == ["CREATED", "SUBMITTED", "CANCELLED"]


def test_bill_request_posting_deducts_the_own_vehicle_exactly_once_and_requests_cannot_oversell(client, world):
    stock_godown(client, world, 100)
    load_vehicle(client, world, 20)
    sm, off = H(client, world, "salesman"), H(client, world, "office")
    case = unit(world.product, "CASE")
    one = lambda n: {"customerId": str(world.cust1), "items": [{"productId": str(world.product), "packagingOptionId": case, "quantity": n}]}  # noqa: E731
    a = client.post(f"{API}/bill-requests", headers=sm, json=one(2)).json()                       # 18 of the 20 pieces
    assert client.post(f"{API}/bill-requests/{a['id']}/submit", headers=sm).status_code == 200
    b = client.post(f"{API}/bill-requests", headers=sm, json=one(1))                              # 9 more would exceed what is left once the first is counted
    assert b.status_code == 409 and b.json()["code"] == "INSUFFICIENT_STOCK"
    assert client.post(f"{API}/bill-requests/{a['id']}/approve", headers=off, json={}).status_code == 200
    p = client.post(f"{API}/bill-requests/{a['id']}/post", headers=off)
    assert p.status_code == 200 and p.json()["status"] == "FULFILLED" and p.json()["orderNumber"]
    oid = p.json()["orderId"]
    assert bal(world.vloc, world.product) == 2 and bal(world.godown, world.product) == 80 and movements(oid) == [("SALE_OUT", -18)]
    client.post(f"{API}/bill-requests/{a['id']}/post", headers=off)
    assert bal(world.vloc, world.product) == 2 and len(movements(oid)) == 1                       # a repeat never deducts again
    sale = client.get(f"{API}/orders/{oid}", headers=sm).json()                                   # the salesman sees his own sale, quantities only
    assert sale["orderType"] == "FIELD_SALE" and not (keys_in(sale) & (PRICE_KEYS - SALESMAN_MAY_SEE))
    assert client.get(f"{API}/orders/{oid}", headers=H(client, world, "office")).json()["grandTotal"] == "600.00"
    rejected = client.post(f"{API}/bill-requests", headers=sm, json=one(0))
    assert rejected.status_code == 422


def test_salesman_responses_never_contain_a_price_key_anywhere(client, world):
    stock_godown(client, world, 50)
    load_vehicle(client, world, 30)
    done = None
    from tests.test_phase2 import bill_to_sale
    done = bill_to_sale(client, world)
    sm = H(client, world, "salesman")
    paths = ["/products", f"/products/{world.product}", f"/products/{world.product}/order-units", "/orders/catalogue", "/orders", f"/orders/{done['orderId']}", "/sales", "/sales/dashboard",
             "/sales/customers", "/bill-requests", f"/bill-requests/{done['id']}", "/customer-requests", "/inventory/my-stock", "/closings/preview", "/closings",
             "/users", "/agency/profile", "/requests/counts"]
    for path in paths:
        r = client.get(f"{API}{path}", headers=sm)
        assert r.status_code == 200, (path, r.status_code, r.text[:200])
        bad = keys_in(r.json()) & ((PRICE_KEYS - SALESMAN_MAY_SEE) | {"unitCost", "costPrice", "totalCost", "stockValue"})
        assert not bad, (path, bad)


def test_request_endpoints_are_closed_to_customers_and_anonymous(client, world):
    cu = H(client, world, "cust_user1")
    for method, path in (("get", "/bill-requests"), ("get", "/customer-requests"), ("post", "/bill-requests"), ("post", "/customer-requests"), ("get", "/requests/counts")):
        assert getattr(client, method)(f"{API}{path}", headers=cu, **({"json": {}} if method == "post" else {})).status_code == 403
    assert client.get(f"{API}/bill-requests").status_code == 401
    assert client.get(f"{API}/customer-requests").status_code == 401
