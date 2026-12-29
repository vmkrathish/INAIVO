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
        assert set(card) <= {"displayName", "legalName", "ownerName", "gstin", "upiId", "upiPayeeName", "phone", "email", "addressBlock", "addressLine1", "addressLine2", "locality", "city", "postalCode", "logoFileId"}, card   # the UPI id is public payment information
        assert card["displayName"] == "Test Agency"
        if who == "office":   # office staff keep the read-only identity card; customers get the header name/logo and UPI details, a salesman also what the receipt prints
            assert card["ownerName"] == "Test Owner" and card["gstin"] == "33AAAAA0000A1Z5"
            assert card["addressBlock"] == "12 Market Road, Near Bus Stand, Salem, Tamil Nadu - 636001, India"
        elif who == "salesman":
            assert card["phone"] == full["phone"] and card["gstin"] == full["gstin"] and card["addressLine1"] == full["addressLine1"], card
            assert all(card.get(k) is None for k in ("ownerName", "legalName", "email", "addressBlock")), card
        else:
            assert all(card.get(k) is None for k in ("ownerName", "legalName", "gstin", "phone", "email", "addressBlock", "addressLine1", "city", "postalCode")), card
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

    no_route = client.post(f"{API}/customer-requests/{req['id']}/approve", headers=off, json={"temporaryPassword": "Temp#Pass123"})
    assert no_route.status_code == 400 and no_route.json()["code"] == "ROUTE_REQUIRED"
    route = osql("select route_id from salesman_route_assignments where salesman_id = :s", s=world.salesman)[0][0]
    ok = client.post(f"{API}/customer-requests/{req['id']}/approve", headers=off, json={"temporaryPassword": "Temp#Pass123", "routeId": str(route)})
    assert ok.status_code == 200, ok.text
    done = ok.json()
    assert done["status"] == "APPROVED" and done["reviewedByName"] == "Office User" and done["customerId"] and [e["event"] for e in done["events"]] == ["SUBMITTED", "APPROVED"]
    assert osql("select count(*) from customers where id = :c", c=done["customerId"])[0][0] == 1
    assert client.post(f"{API}/customer-requests/{req['id']}/approve", headers=off, json={"temporaryPassword": "Temp#Pass123", "routeId": str(route)}).status_code == 409   # only once
    mine = client.get(f"{API}/customer-requests", headers=sm).json()                                                               # the salesman sees his own status
    assert [x["status"] for x in mine["items"] if x["id"] == req["id"]] == ["APPROVED"]


def world_phone(world, who):
    return world.users[who]


def test_rejected_requests_leave_existing_data_untouched_and_location_updates_are_reviewed(client, world):
    sm, off = H(client, world, "salesman"), H(client, world, "office")
    cust = osql("select latitude, longitude from customers where id = :c", c=world.cust1)[0]
    r = client.post(f"{API}/customer-requests", headers=sm, json={"requestType": "LOCATION_UPDATE", "customerId": str(world.cust1), "latitude": "11.664300", "longitude": "78.146000"})
    assert r.status_code == 201, r.text
    rid = r.json()["id"]
    assert osql("select latitude, longitude from customers where id = :c", c=world.cust1)[0] == cust                                  # pending: the customer is unchanged
    assert client.post(f"{API}/customer-requests", headers=sm, json={"requestType": "LOCATION_UPDATE", "customerId": str(world.cust1), "latitude": "11.7", "longitude": "78.2"}).status_code == 409
    other = client.post(f"{API}/customer-requests", headers=sm, json={"requestType": "LOCATION_UPDATE", "customerId": str(world.cust2), "latitude": "11.7", "longitude": "78.2"})
    assert other.status_code in (403, 404)                                                                                              # not his customer (unchanged by 0061)
    assert client.post(f"{API}/customer-requests/{rid}/reject", headers=off, json={"reason": ""}).status_code == 422                     # a reason is required
    rej = client.post(f"{API}/customer-requests/{rid}/reject", headers=off, json={"reason": "Wrong shop"})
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


# ---- bill requests are gone; direct route sales replace them ---------------------------------------------------------------------------------------------------

def test_the_bill_request_api_no_longer_exists_for_any_role(client, world):
    for who in ("admin", "office", "salesman"):
        h = H(client, world, who)
        for method, path in (("get", "/bill-requests"), ("post", "/bill-requests"), ("get", f"/bill-requests/{uuid.uuid4()}"), ("post", f"/bill-requests/{uuid.uuid4()}/post")):
            assert getattr(client, method)(f"{API}{path}", headers=h, **({"json": {}} if method == "post" else {})).status_code in (404, 405), (who, method, path)
    assert "request:bill:create" not in __import__("app.security.permissions", fromlist=["x"]).ROLE_PERMISSIONS["SALESMAN"]


def test_only_a_salesman_can_ever_hold_the_sale_direct_permission(client, world):
    from app.security.permissions import ROLE_PERMISSIONS, permissions_for
    assert [r for r, perms in ROLE_PERMISSIONS.items() if "sale:direct" in perms or "sale:create" in perms] == []      # never in the fixed table
    assert [r for r in ROLE_PERMISSIONS if "sale:direct" in permissions_for(r)] == ["SALESMAN"]                         # only when the owner's switch is on (the test environment turns it on)
    for who in ("admin", "office", "cust_user1"):
        assert client.get(f"{API}/sales/dashboard", headers=H(client, world, who)).status_code == 403
        assert client.get(f"{API}/sales/customers", headers=H(client, world, who)).status_code == 403


def test_salesman_responses_never_contain_a_price_key_anywhere(client, world):
    stock_godown(client, world, 50)
    load_vehicle(client, world, 30)
    done = None
    from tests.test_phase2 import bill_to_sale
    done = bill_to_sale(client, world)
    sm = H(client, world, "salesman")
    paths = ["/products", f"/products/{world.product}", f"/products/{world.product}/order-units", "/orders/catalogue", "/orders", f"/orders/{done['orderId']}", "/sales", "/sales/dashboard",
             "/sales/customers", "/customer-requests", "/inventory/my-stock", "/closings/preview", "/closings",
             "/users", "/agency/profile", "/requests/counts"]
    for path in paths:
        r = client.get(f"{API}{path}", headers=sm)
        assert r.status_code == 200, (path, r.status_code, r.text[:200])
        bad = keys_in(r.json()) & ((PRICE_KEYS - SALESMAN_MAY_SEE) | {"unitCost", "costPrice", "totalCost", "stockValue"})
        if path == f"/orders/{done['orderId']}": bad -= {"lineTotal", "subtotal"}     # his own order's server-calculated line totals and subtotal are his to read (read-only); nothing else
        assert not bad, (path, bad)


def test_request_endpoints_are_closed_to_customers_and_anonymous(client, world):
    cu = H(client, world, "cust_user1")
    for method, path in (("get", "/customer-requests"), ("post", "/sales"), ("post", "/customer-requests"), ("get", "/requests/counts")):
        assert getattr(client, method)(f"{API}{path}", headers=cu, **({"json": {}} if method == "post" else {})).status_code == 403
    assert client.post(f"{API}/sales").status_code == 401
    assert client.get(f"{API}/customer-requests").status_code == 401
