import uuid

import pytest
from sqlalchemy import text

from app.main import app
from app.storage.supabase import get_storage
from tests.conftest import PW, _owner, hdr, login, osql
from tests.fake_storage import Fake

NEW_PW = "a-Fresh-and-long-passphrase-9"


def H(client, world, who):
    return hdr(login(client, world.users[who])["accessToken"])


def category(world):
    return str(osql("select category_id from products where id = :p", p=world.product)[0][0])


_BRANDS: dict = {}


def mapped_brand(world) -> str:
    """A brand with a Category and a Manufacturer configured (a product takes both from its brand)."""
    if world.s not in _BRANDS:
        m = osql("insert into manufacturers (name) values (:n) returning id", n=f"Maker {world.s}")[0][0]
        _BRANDS[world.s] = str(osql("insert into brands (name, manufacturer_id, category_id) values (:n, :m, :c) returning id", n=f"Brand {world.s}", m=m, c=category(world))[0][0])
    return _BRANDS[world.s]


def body(world, **kw):
    code = "T" + uuid.uuid4().hex[:7].upper()
    return {"productCode": code, "name": "Demo Beverage " + code, "brandId": mapped_brand(world), "piecesPerCase": 10, "pieceMrp": "40", "retailerCasePrice": "350", **kw}


# ---- the pricing presentation you specified ---------------------------------------------------------------------------------------------------
def test_the_agreed_example_10_pieces_mrp_40_case_mrp_400_retailer_350(client, world):
    r = client.post("/api/v1/products", headers=H(client, world, "admin"), json=body(world, approveNow=True))
    assert r.status_code == 201, r.text
    p = r.json()
    assert (p["piecesPerCase"], p["pieceMrp"], p["caseMrp"], p["retailerCasePrice"], p["status"]) == (10, "40.00", "400.00", "350.00", "APPROVED")
    assert not [k for k in p if "piece" in k.lower() and "price" in k.lower()]  # no retailer price per piece, anywhere
    assert "packagingOptions" not in p and "amount" not in str(list(p)).lower()


def test_a_retailer_price_above_the_case_mrp_and_bad_money_are_refused(client, world):
    a = H(client, world, "admin")
    r = client.post("/api/v1/products", headers=a, json=body(world, retailerCasePrice="400.01"))
    assert r.status_code == 400 and r.json()["code"] == "PRICE_ABOVE_MRP"
    assert client.post("/api/v1/products", headers=a, json=body(world, retailerCasePrice="400")).status_code == 201  # equal to MRP is allowed
    assert client.post("/api/v1/products", headers=a, json=body(world, pieceMrp="40.123")).status_code == 422
    assert client.post("/api/v1/products", headers=a, json=body(world, pieceMrp="-1")).status_code == 422
    assert client.post("/api/v1/products", headers=a, json=body(world, piecesPerCase=10, halfCasePieces=10)).json()["code"] == "INVALID_PACKAGING"
    assert client.post("/api/v1/products", headers=a, json=body(world, piecesPerCase=10, halfCasePieces=5, quarterCasePieces=5)).json()["code"] == "INVALID_PACKAGING"
    assert client.post("/api/v1/products", headers=a, json=body(world, brandId=str(uuid.uuid4()))).json()["code"] == "REFERENCE_NOT_FOUND"


def test_duplicate_code_and_barcode_are_conflicts(client, world):
    a = H(client, world, "admin")
    first = body(world, barcode="BC" + uuid.uuid4().hex[:8])
    assert client.post("/api/v1/products", headers=a, json=first).status_code == 201
    assert client.post("/api/v1/products", headers=a, json={**body(world), "productCode": first["productCode"]}).json()["code"] == "PRODUCT_CODE_EXISTS"
    assert client.post("/api/v1/products", headers=a, json=body(world, barcode=first["barcode"])).json()["code"] == "BARCODE_EXISTS"


# ---- approval workflow -------------------------------------------------------------------------------------------------------------------------
def test_office_proposes_the_administrator_approves_and_only_the_administrator(client, world):
    office, admin, cust = H(client, world, "office"), H(client, world, "admin"), H(client, world, "cust_user1")
    p = client.post("/api/v1/products", headers=office, json=body(world)).json()
    assert p["status"] == "PENDING" and p["pendingPrice"]["retailerCasePrice"] == "350.00" and p["retailerCasePrice"] is None
    assert client.post("/api/v1/products", headers=office, json=body(world, approveNow=True)).status_code == 403
    assert client.post("/api/v1/products", headers=cust, json=body(world)).status_code == 403
    pending = client.get("/api/v1/approvals", headers=office).json()
    assert p["id"] in [x["id"] for x in pending["products"]] and p["pendingPrice"]["id"] in [x["id"] for x in pending["prices"]]
    for who in (office, cust):
        assert client.post(f"/api/v1/products/{p['id']}/approve", headers=who).status_code == 403
        assert client.post(f"/api/v1/prices/{p['pendingPrice']['id']}/approve", headers=who).status_code == 403
    assert client.post(f"/api/v1/products/{p['id']}/reject", headers=admin, json={"reason": "x"}).status_code == 422  # a real reason is required
    assert client.post(f"/api/v1/products/{p['id']}/approve", headers=admin).json()["status"] == "APPROVED"
    assert client.post(f"/api/v1/prices/{p['pendingPrice']['id']}/approve", headers=admin).status_code == 204
    done = client.get(f"/api/v1/products/{p['id']}", headers=cust).json()
    assert (done["pieceMrp"], done["caseMrp"], done["retailerCasePrice"], done["pendingPrice"]) == ("40.00", "400.00", "350.00", None)
    assert client.post(f"/api/v1/products/{p['id']}/approve", headers=admin).status_code == 409  # already decided


def test_a_rejected_product_can_be_corrected_and_resubmitted_by_office(client, world):
    office, admin = H(client, world, "office"), H(client, world, "admin")
    p = client.post("/api/v1/products", headers=office, json=body(world)).json()
    r = client.post(f"/api/v1/products/{p['id']}/reject", headers=admin, json={"reason": "Wrong category"})
    assert r.json()["status"] == "REJECTED" and r.json()["rejectionReason"] == "Wrong category"
    fixed = client.patch(f"/api/v1/products/{p['id']}", headers=office, json={"name": "Corrected name"})
    assert fixed.status_code == 200 and fixed.json()["status"] == "PENDING" and fixed.json()["rejectionReason"] is None


# ---- editing -------------------------------------------------------------------------------------------------------------------------------------
def test_editing_an_approved_product_office_submits_admin_applies(client, world):
    office, admin = H(client, world, "office"), H(client, world, "admin")
    pid = str(world.product)
    r = client.patch(f"/api/v1/products/{pid}", headers=office, json={"description": "Renamed by office"})
    assert r.status_code == 202 and r.json()["description"] != "Renamed by office" and r.json()["pendingChangeRequests"] >= 1  # nothing changed yet
    cr = next(c for c in client.get("/api/v1/approvals", headers=admin).json()["changeRequests"] if c["productId"] == pid and c["proposedData"].get("description") == "Renamed by office")
    assert client.post(f"/api/v1/change-requests/{cr['id']}/approve", headers=office).status_code == 403
    assert client.post(f"/api/v1/change-requests/{cr['id']}/approve", headers=admin).status_code == 204
    assert client.get(f"/api/v1/products/{pid}", headers=admin).json()["description"] == "Renamed by office"
    r = client.patch(f"/api/v1/products/{pid}", headers=office, json={"description": "Never applied"})
    cr2 = next(c for c in client.get("/api/v1/approvals", headers=admin).json()["changeRequests"] if c["proposedData"].get("description") == "Never applied")
    assert client.post(f"/api/v1/change-requests/{cr2['id']}/reject", headers=admin, json={"reason": "Not needed"}).status_code == 204
    assert client.get(f"/api/v1/products/{pid}", headers=admin).json()["description"] == "Renamed by office"
    assert client.patch(f"/api/v1/products/{pid}", headers=admin, json={"description": "Direct by admin"}).status_code == 200  # the approver edits directly


def test_only_an_administrator_can_deactivate_and_the_catalogue_follows(client, world):
    office, admin, cust = H(client, world, "office"), H(client, world, "admin"), H(client, world, "cust_user1")
    pid = str(world.new_product())
    assert client.patch(f"/api/v1/products/{pid}", headers=office, json={"status": "INACTIVE"}).status_code == 403
    assert client.patch(f"/api/v1/products/{pid}", headers=admin, json={"status": "INACTIVE"}).json()["status"] == "INACTIVE"
    assert pid not in {i["id"] for i in client.get("/api/v1/products", headers=cust).json()}
    assert pid in {i["id"] for i in client.get("/api/v1/products?status=INACTIVE", headers=admin).json()}
    assert pid not in {i["id"] for i in client.get("/api/v1/products?status=INACTIVE", headers=cust).json()}  # shops cannot ask for other statuses
    assert client.patch(f"/api/v1/products/{pid}", headers=admin, json={"status": "APPROVED"}).json()["status"] == "APPROVED"


def test_search_and_filters(client, world):
    admin = H(client, world, "admin")
    # A 4-character slice of a random 8-hex code matched other tests' random codes now and then (16-bit space, thousands of products), so the
    # partial-code search uses a code with a long unique tail: the slice is still a partial match, but nothing else can contain it.
    uniq = uuid.uuid4().hex[:12].upper()
    b = body(world, name="Zesty Orange Squash", barcode="ZQ" + uuid.uuid4().hex[:12], productCode="SRCH" + uniq)
    client.post("/api/v1/products", headers=admin, json={**b, "approveNow": True})
    for q in (uniq[2:10], "zesty orange", b["barcode"]):
        assert [i["productCode"] for i in client.get("/api/v1/products", params={"search": q}, headers=admin).json()] == [b["productCode"]], q
    assert client.get("/api/v1/products", params={"search": "%"}, headers=admin).json() == []  # LIKE wildcards are escaped, not interpreted


# ---- pricing ----------------------------------------------------------------------------------------------------------------------------------------
def test_price_proposals_history_and_snapshots(client, world):
    office, admin, cust = H(client, world, "office"), H(client, world, "admin"), H(client, world, "cust_user1")
    pid = str(world.product)
    assert client.post(f"/api/v1/products/{pid}/prices", headers=cust, json={"pieceMrp": "40", "retailerCasePrice": "300"}).status_code == 403
    assert client.post(f"/api/v1/products/{pid}/prices", headers=office, json={"pieceMrp": "40", "retailerCasePrice": "300", "approveNow": True}).status_code == 403
    assert client.post(f"/api/v1/products/{pid}/prices", headers=office, json={"pieceMrp": "30", "retailerCasePrice": "271"}).json()["code"] == "PRICE_ABOVE_MRP"  # 9 x 30 = 270
    r = client.post(f"/api/v1/products/{pid}/prices", headers=office, json={"pieceMrp": "45.50", "retailerCasePrice": "380"})
    assert r.status_code == 201 and r.json()[0]["approvalStatus"] == "PENDING" and r.json()[0]["caseMrp"] == "409.50"
    assert client.post(f"/api/v1/products/{pid}/prices", headers=office, json={"pieceMrp": "46", "retailerCasePrice": "380"}).json()["code"] == "PRICE_PENDING"
    assert client.get(f"/api/v1/products/{pid}", headers=cust).json()["retailerCasePrice"] == "300.00"  # nothing changes until approved
    pending_id = r.json()[0]["id"]
    assert client.post(f"/api/v1/prices/{pending_id}/approve", headers=admin).status_code == 204
    now = client.get(f"/api/v1/products/{pid}", headers=cust).json()
    assert (now["pieceMrp"], now["caseMrp"], now["retailerCasePrice"]) == ("45.50", "409.50", "380.00")
    history = client.get(f"/api/v1/products/{pid}/prices", headers=office).json()
    assert [h["approvalStatus"] for h in history] == ["APPROVED", "APPROVED"] and history[0]["effectiveTo"] is None and history[1]["effectiveTo"] is not None
    assert history[0]["piecesPerCase"] == 9 and history[0]["approvedByName"] == "Admin User"
    assert client.get(f"/api/v1/products/{pid}/prices", headers=cust).status_code == 403
    rej = client.post(f"/api/v1/products/{pid}/prices", headers=office, json={"pieceMrp": "50", "retailerCasePrice": "400"}).json()[0]["id"]
    assert client.post(f"/api/v1/prices/{rej}/reject", headers=admin, json={"reason": "Too high"}).status_code == 204
    assert client.get(f"/api/v1/products/{pid}", headers=cust).json()["retailerCasePrice"] == "380.00"
    assert client.get(f"/api/v1/products/{pid}/prices", headers=admin).json()[0]["rejectionReason"] == "Too high"


def test_packaging_is_applied_by_admin_only_validated_and_keeps_internal_unit_prices(client, world):
    office, admin = H(client, world, "office"), H(client, world, "admin")
    pid = str(world.product)
    asked = client.put(f"/api/v1/products/{pid}/packaging", headers=office, json={"piecesPerCase": 12})
    assert asked.status_code == 202 and asked.json()["packaging"]["piecesPerCase"] == 9   # office staff can only ask: the approved packaging stays until an administrator decides
    assert client.put(f"/api/v1/products/{pid}/packaging", headers=H(client, world, "salesman"), json={"piecesPerCase": 12}).status_code == 403
    assert client.put(f"/api/v1/products/{pid}/packaging", headers=admin, json={"piecesPerCase": 12, "halfCasePieces": 12}).json()["code"] == "INVALID_PACKAGING"
    r = client.put(f"/api/v1/products/{pid}/packaging", headers=admin, json={"piecesPerCase": 12, "halfCasePieces": 6})
    assert r.json()["packaging"] == {"piecesPerCase": 12, "halfCasePieces": 6, "quarterCasePieces": None}
    units = {u["unitCode"]: u["amount"] for u in client.get(f"/api/v1/products/{pid}/order-units", headers=admin).json()}
    assert units == {"CASE": "300.00", "HALF_CASE": "150.00", "PIECE": "25.00"}  # the internal proportional prices follow the new packaging
    assert r.json()["caseMrp"] is None or r.json()["pieceMrp"] is not None


# ---- categories, brands, manufacturers ------------------------------------------------------------------------------------------------------------
def test_masters(client, world):
    office, admin, cust = H(client, world, "office"), H(client, world, "admin"), H(client, world, "cust_user1")
    name = "Cat " + uuid.uuid4().hex[:6]
    c = client.post("/api/v1/masters/categories", headers=office, json={"name": name, "description": "d"})
    assert c.status_code == 201 and c.json()["productCount"] == 0
    assert client.post("/api/v1/masters/categories", headers=admin, json={"name": name.lower()}).json()["code"] == "NAME_EXISTS"
    assert client.post("/api/v1/masters/categories", headers=cust, json={"name": "x"}).status_code == 403
    m = client.post("/api/v1/masters/manufacturers", headers=admin, json={"name": "Maker " + uuid.uuid4().hex[:6]}).json()
    b = client.post("/api/v1/masters/brands", headers=admin, json={"name": "Brand " + uuid.uuid4().hex[:6], "manufacturerId": m["id"]}).json()
    assert b["manufacturer"] == m["name"]
    off = client.put(f"/api/v1/masters/brands/{b['id']}", headers=admin, json={"name": b["name"], "manufacturerId": m["id"], "active": False}).json()
    assert off["active"] is False
    assert client.get("/api/v1/masters/colours", headers=admin).status_code == 404
    assert client.get("/api/v1/masters/brands", headers=cust).status_code == 403


# ---- users ---------------------------------------------------------------------------------------------------------------------------------------------
def phone():
    return "6" + str(uuid.uuid4().int)[:9]


def test_creating_all_four_roles_with_their_own_data(client, world):
    admin = H(client, world, "admin")
    route = osql("select route_id from salesman_route_assignments where salesman_id = :s", s=world.salesman)[0][0]
    veh = osql("insert into vehicles (registration_number, vehicle_name) values (:r, 'Van X') returning id", r="V" + uuid.uuid4().hex[:6])[0][0]
    cust = client.post("/api/v1/users", headers=admin, json={"fullName": "Shop Owner", "phone": phone(), "password": NEW_PW, "role": "CUSTOMER", "shopName": "Corner Shop", "ownerName": "Shop Owner",
                                                          "address": "1 Lane", "city": "Town", "postalCode": "600001", "creditLimit": "25000.50", "gstin": "33ABCDE1234F1Z5", "routeId": str(route)})
    assert cust.status_code == 201, cust.text
    d = client.get(f"/api/v1/users/{cust.json()['id']}", headers=admin).json()
    assert d["role"] == "CUSTOMER" and d["mustChangePassword"] is True and d["shopName"] == "Corner Shop" and d["routeName"].startswith("Test Route")
    assert d["customer"]["creditLimit"] == "25000.50" and d["customer"]["gstin"] == "33ABCDE1234F1Z5"
    assert osql("select count(*) from customer_route_assignments a join customers c on c.id = a.customer_id where c.user_id = :u", u=cust.json()["id"])[0][0] == 1
    sal = client.post("/api/v1/users", headers=admin, json={"fullName": "Driver", "phone": phone(), "password": NEW_PW, "role": "SALESMAN", "routeId": str(route), "vehicleId": str(veh)})
    assert sal.status_code == 201, sal.text
    s = client.get(f"/api/v1/users/{sal.json()['id']}", headers=admin).json()["salesman"]
    assert s["routeMode"] == "ALL" and s["routeId"] is None and s["vehicleId"] == str(veh) and s["vehicleName"] == "Van X"
    for role in ("OFFICE_STAFF", "ADMIN"):
        assert client.post("/api/v1/users", headers=admin, json={"fullName": role.title(), "phone": phone(), "password": NEW_PW, "role": role}).status_code == 201
    assert client.post("/api/v1/users", headers=admin, json={"fullName": "x", "phone": phone(), "password": NEW_PW, "role": "OFFICE_STAFF", "vehicleId": str(veh)}).status_code == 422
    assert client.post("/api/v1/users", headers=admin, json={"fullName": "x", "phone": phone(), "password": NEW_PW, "role": "CUSTOMER"}).status_code == 422  # shop details required
    assert client.post("/api/v1/users", headers=admin, json={"fullName": "x", "phone": phone(), "password": NEW_PW, "role": "SALESMAN", "routeId": str(uuid.uuid4())}).json()["code"] == "ROUTE_NOT_FOUND"


def test_list_search_filter_counts_and_permissions(client, world):
    admin, office, sales = H(client, world, "admin"), H(client, world, "office"), H(client, world, "salesman")
    tag = "Qx" + uuid.uuid4().hex[:5]
    for i in range(3):
        client.post("/api/v1/users", headers=admin, json={"fullName": f"{tag} Person {i}", "phone": phone(), "password": NEW_PW, "role": "OFFICE_STAFF"})
    page = client.get("/api/v1/users", params={"search": tag, "role": "OFFICE_STAFF", "limit": 2}, headers=admin).json()
    assert page["total"] == 3 and len(page["items"]) == 2
    assert page["total"] == 3 and set(page["countsByRole"]) == {"ADMIN", "OFFICE_STAFF", "SALESMAN", "CUSTOMER"}
    assert client.get("/api/v1/users", params={"search": tag, "role": "CUSTOMER"}, headers=admin).json()["total"] == 0
    assert client.get("/api/v1/users", params={"search": "%"}, headers=admin).json()["total"] == 0
    assert client.get("/api/v1/users", params={"role": "GOD"}, headers=admin).status_code == 422
    assert client.get("/api/v1/users", headers=office).status_code == 200 and client.get("/api/v1/users?role=ADMIN", headers=sales).status_code == 403


def test_update_assign_and_the_role_rules(client, world):
    admin, office = H(client, world, "admin"), H(client, world, "office")
    r1 = osql("insert into routes (route_name) values (:n) returning id", n="R1 " + uuid.uuid4().hex[:5])[0][0]
    r2 = osql("insert into routes (route_name) values (:n) returning id", n="R2 " + uuid.uuid4().hex[:5])[0][0]
    v1 = osql("insert into vehicles (registration_number, vehicle_name) values (:r, 'A') returning id", r="A" + uuid.uuid4().hex[:6])[0][0]
    sal = client.post("/api/v1/users", headers=admin, json={"fullName": "Mover", "phone": phone(), "password": NEW_PW, "role": "SALESMAN", "routeId": str(r1), "vehicleId": str(v1)}).json()["id"]
    other = client.post("/api/v1/users", headers=admin, json={"fullName": "Other", "phone": phone(), "password": NEW_PW, "role": "SALESMAN"}).json()["id"]
    assert client.patch(f"/api/v1/users/{other}", headers=admin, json={"vehicleId": str(v1)}).json()["salesman"]["vehicleId"] == str(v1)  # a vehicle may have several salesmen
    assert osql("select count(*) from vehicle_assignments where vehicle_id = :v and assigned_to is null", v=v1)[0][0] == 2
    assert client.patch(f"/api/v1/users/{sal}", headers=admin, json={"routeId": str(r2)}).json()["salesman"]["routeMode"] == "ALL"
    assert osql("select count(*) from salesman_route_assignments where salesman_id = :s and (effective_to is null or effective_to >= current_date)", s=sal)[0][0] == 1
    assert client.patch(f"/api/v1/users/{sal}", headers=admin, json={"clearVehicle": True}).json()["salesman"]["vehicleId"] is None
    assert client.patch(f"/api/v1/users/{other}", headers=admin, json={"vehicleId": str(v1)}).json()["salesman"]["vehicleId"] == str(v1)  # still on it
    cust = client.post("/api/v1/users", headers=admin, json={"fullName": "C", "phone": phone(), "password": NEW_PW, "role": "CUSTOMER", "shopName": "S", "ownerName": "O", "address": "A", "city": "C", "postalCode": "600001"}).json()["id"]
    assert client.patch(f"/api/v1/users/{cust}", headers=office, json={"shopName": "Renamed Shop", "creditLimit": "100"}).json()["customer"]["shopName"] == "Renamed Shop"  # office manages customers
    assert client.patch(f"/api/v1/users/{sal}", headers=office, json={"fullName": "Nope"}).status_code == 403  # ...and nobody else
    assert client.post(f"/api/v1/users/{cust}/reset-password", headers=office, json={"newPassword": NEW_PW}).status_code == 403
    assert client.patch(f"/api/v1/users/{cust}", headers=admin, json={"phone": world.users["office"]}).json()["code"] == "ACCOUNT_EXISTS"


def test_deactivation_signs_the_person_out_and_the_last_administrator_is_protected(client, world, monkeypatch):
    admin = H(client, world, "admin")
    staff = client.post("/api/v1/users", headers=admin, json={"fullName": "Leaver", "phone": (p := phone()), "password": NEW_PW, "role": "OFFICE_STAFF"}).json()["id"]
    tokens = login(client, p, NEW_PW)
    assert client.patch(f"/api/v1/users/{staff}", headers=admin, json={"status": "INACTIVE"}).json()["status"] == "INACTIVE"
    assert client.post("/api/v1/auth/refresh", json={"refreshToken": tokens["refreshToken"]}).status_code == 401
    assert client.post("/api/v1/auth/login", json={"identifier": p, "password": NEW_PW}).status_code == 401
    assert client.patch(f"/api/v1/users/{world.admin}", headers=admin, json={"status": "INACTIVE"}).status_code in (200, 400)  # someone else's admin row, other admins exist
    me = client.get("/api/v1/auth/me", headers=admin).json()["id"]
    assert client.patch(f"/api/v1/users/{me}", headers=admin, json={"status": "INACTIVE"}).json()["code"] == "SELF_DEACTIVATION"
    a2 = client.post("/api/v1/users", headers=admin, json={"fullName": "A2", "phone": phone(), "password": NEW_PW, "role": "ADMIN"}).json()["id"]
    monkeypatch.setattr("app.services.users._other_active_admin", lambda db, uid: False)
    assert client.patch(f"/api/v1/users/{a2}", headers=admin, json={"status": "INACTIVE"}).json()["code"] == "LAST_ADMIN"


def test_the_database_itself_refuses_to_remove_the_last_active_administrator():
    with _owner.connect() as c:
        c.execute(text("insert into users (full_name, phone, password_hash, role) values ('Sole', :p, 'x', 'ADMIN')"), {"p": phone()})
        c.execute(text("update users set status = 'INACTIVE' where role = 'ADMIN' and full_name <> 'Sole'"))
        for sql in ("update users set status = 'INACTIVE' where full_name = 'Sole'", "update users set role = 'OFFICE_STAFF' where full_name = 'Sole'", "delete from users where full_name = 'Sole'"):
            with pytest.raises(Exception, match="at least one active administrator"):
                c.execute(text("savepoint s"))
                try:
                    c.execute(text(sql))
                finally:
                    c.execute(text("rollback to savepoint s"))
        c.rollback()


# ---- passwords ----------------------------------------------------------------------------------------------------------------------------------------
def test_a_temporary_password_must_be_changed_before_anything_else_works(client, world):
    admin = H(client, world, "admin")
    p = phone()
    uid = client.post("/api/v1/users", headers=admin, json={"fullName": "New Hire", "phone": p, "password": NEW_PW, "role": "OFFICE_STAFF"}).json()["id"]
    first = login(client, p, NEW_PW)
    assert first["user"]["mustChangePassword"] is True
    h = hdr(first["accessToken"])
    blocked = client.get("/api/v1/products", headers=h)
    assert blocked.status_code == 403 and blocked.json()["code"] == "PASSWORD_CHANGE_REQUIRED"
    for path in ("/api/v1/users", "/api/v1/agency/profile", "/api/v1/dashboard", "/api/v1/approvals"):
        assert client.get(path, headers=h).json()["code"] == "PASSWORD_CHANGE_REQUIRED", path
    assert client.post("/api/v1/files/upload-url", headers=h, json={"purpose": "product_image", "filename": "a.png", "mimeType": "image/png", "sizeBytes": 10}).status_code == 403
    assert client.get("/api/v1/auth/me", headers=h).json()["mustChangePassword"] is True  # still able to see who they are
    other_device = login(client, p, NEW_PW)
    change = "/api/v1/auth/change-password"
    assert client.post(change, headers=h, json={"currentPassword": "wrong-password-here", "newPassword": "Another-long-passphrase-1"}).json()["code"] == "WRONG_PASSWORD"
    assert client.post(change, headers=h, json={"currentPassword": NEW_PW, "newPassword": NEW_PW}).json()["code"] == "PASSWORD_UNCHANGED"
    assert client.post(change, headers=h, json={"currentPassword": NEW_PW, "newPassword": "short"}).status_code == 422
    assert client.post(change, headers=h, json={"currentPassword": NEW_PW, "newPassword": "aaaaaaaaaaaaaaaaaaaaa"}).json()["code"] == "PASSWORD_TOO_SIMPLE"
    assert client.post(change, headers=h, json={"currentPassword": NEW_PW, "newPassword": f"x{p}x-Long-enough"}).json()["code"] == "PASSWORD_PERSONAL"
    assert client.post(change, headers=h, json={"currentPassword": NEW_PW, "newPassword": "Brand-new-long-passphrase-7"}).status_code == 204
    assert client.get("/api/v1/products", headers=h).status_code == 200 and client.get("/api/v1/auth/me", headers=h).json()["mustChangePassword"] is False
    assert client.post("/api/v1/auth/login", json={"identifier": p, "password": NEW_PW}).status_code == 401
    assert login(client, p, "Brand-new-long-passphrase-7")["user"]["mustChangePassword"] is False
    assert client.post("/api/v1/auth/refresh", json={"refreshToken": other_device["refreshToken"]}).status_code == 401  # every other session was ended
    assert osql("select password_changed_at is not null and not must_change_password from users where id = :i", i=uid)[0][0] is True


def test_password_policy_is_six_characters_in_every_flow(client, world):
    """Length 6 is the only length rule: no upper/lower/digit/symbol requirements, and `srs@2006` is fine. Same rule for create, forced change, normal change and admin reset."""
    admin = H(client, world, "admin")
    mk = lambda ph, pw: client.post("/api/v1/users", headers=admin, json={"fullName": "Pol Icy", "phone": ph, "password": pw, "role": "OFFICE_STAFF"})
    assert mk(phone(), "ab123").status_code == 422          # 5 characters: refused
    assert mk(phone(), "ab12c#").status_code == 201         # exactly 6: accepted
    p = phone()
    uid = mk(p, "srs@2006").json()["id"]                    # the temporary password from the requirement
    first = login(client, p, "srs@2006")
    assert first["user"]["mustChangePassword"] is True
    h, change = hdr(first["accessToken"]), "/api/v1/auth/change-password"
    assert client.post(change, headers=h, json={"currentPassword": "srs@2006", "newPassword": "qw12e"}).status_code == 422       # forced change: 5 refused
    assert client.post(change, headers=h, json={"currentPassword": "srs@2006", "newPassword": "qw12e!"}).status_code == 204       # forced change: 6 accepted
    assert client.post(change, headers=h, json={"currentPassword": "qw12e!", "newPassword": "12345"}).status_code == 422          # normal change: 5 refused
    assert client.post(change, headers=h, json={"currentPassword": "qw12e!", "newPassword": "srs@2006"}).status_code == 204       # normal change: srs@2006 accepted
    reset = f"/api/v1/users/{uid}/reset-password"
    assert client.post(reset, headers=admin, json={"newPassword": "12345"}).status_code == 422                                     # admin reset: 5 refused
    assert client.post(reset, headers=admin, json={"newPassword": "zx98c@"}).status_code == 204                                    # admin reset: 6 accepted
    assert login(client, p, "zx98c@")["user"]["mustChangePassword"] is True
    assert osql("select split_part(password_hash, '$', 2) from users where id = :i", i=uid)[0][0] == "argon2id"                    # hashing unchanged


def test_the_published_api_schema_says_six_to_128_for_every_new_password(client):
    """Regression: the browser once showed "String should have at least 12 characters" because a stale server still ran the old schema. The live schema is the source of truth."""
    schemas = client.get("/api/openapi.json").json()["components"]["schemas"]
    for schema, field in (("ChangePasswordRequest", "newPassword"), ("ResetPasswordRequest", "newPassword"), ("CreateUserRequest", "password")):
        prop = schemas[schema]["properties"][field]
        if "anyOf" in prop:   # optional on create / reset: omitted means the standard temporary password
            prop = next(x for x in prop["anyOf"] if x.get("type") == "string")
        assert (prop["minLength"], prop["maxLength"]) == (6, 128), (schema, field, prop)
    assert schemas["ChangePasswordRequest"]["properties"]["currentPassword"]["minLength"] == 1   # current-password verification untouched


def test_eight_characters_pass_and_five_fail_on_the_change_password_endpoint(client, world):
    """`srs@2006` (8 characters) is accepted as a new password, 5 characters are refused, and the stored hash is Argon2id."""
    p = phone()
    assert client.post("/api/v1/users", headers=H(client, world, "admin"), json={"fullName": "Eight Chars", "phone": p, "password": "temp-pass-1", "role": "OFFICE_STAFF"}).status_code == 201
    h, change = hdr(login(client, p, "temp-pass-1")["accessToken"]), "/api/v1/auth/change-password"
    five = client.post(change, headers=h, json={"currentPassword": "temp-pass-1", "newPassword": "srs@2"})
    assert five.status_code == 422 and {"field": "newPassword", "message": "Password must contain at least 6 characters."} in five.json()["fields"]
    assert client.post(change, headers=h, json={"currentPassword": "wrong-current", "newPassword": "srs@2006"}).status_code == 400   # still verified first
    assert client.post(change, headers=h, json={"currentPassword": "temp-pass-1", "newPassword": "srs@2006"}).status_code == 204
    assert login(client, p, "srs@2006")["user"]["mustChangePassword"] is False
    assert osql("select split_part(password_hash, '$', 2) from users where phone = :p", p=p)[0][0] == "argon2id"


def test_change_password_refusals_name_the_field_that_failed(client, world):
    """Regression: the form once showed only "Some fields are not valid". Every refusal now says which field and why, without echoing any password."""
    p = phone()
    admin = H(client, world, "admin")
    assert client.post("/api/v1/users", headers=admin, json={"fullName": "Fld Err", "phone": p, "password": "srs@2006", "role": "OFFICE_STAFF"}).status_code == 201
    h, change = hdr(login(client, p, "srs@2006")["accessToken"]), "/api/v1/auth/change-password"
    r = client.post(change, headers=h, json={"currentPassword": "srs@2006", "newPassword": "12345"})
    assert r.status_code == 422 and r.json()["code"] == "VALIDATION_ERROR"
    assert {"field": "newPassword", "message": "Password must contain at least 6 characters."} in r.json()["fields"]
    assert "12345" not in r.text and "srs@2006" not in r.text
    r = client.post(change, headers=h, json={"currentPassword": "", "newPassword": "srs@2006"})
    assert {"field": "currentPassword", "message": "Enter your current password."} in r.json()["fields"]
    r = client.post(change, headers=h, json={"currentPassword": "not-it-at-all", "newPassword": "qw12e!"})
    assert r.status_code == 400 and r.json()["code"] == "WRONG_PASSWORD"                         # current password is still verified first
    r = client.post(change, headers=h, json={"currentPassword": "srs@2006", "newPassword": "srs@2006"})
    assert r.status_code == 400 and r.json()["code"] == "PASSWORD_UNCHANGED"
    assert client.post(change, headers=h, json={"currentPassword": "srs@2006", "newPassword": "srs@2007"}).status_code == 204   # forced change completes
    assert login(client, p, "srs@2007")["user"]["mustChangePassword"] is False
    r = client.post("/api/v1/auth/login", json={"identifier": p, "password": ""})                 # the sign-in "password" must not get the new-password sentence
    assert r.status_code == 422 and all(f["message"] != "Password must contain at least 6 characters." for f in r.json()["fields"])


def test_admin_reset_makes_the_new_password_temporary_and_ends_sessions(client, world):
    admin = H(client, world, "admin")
    p = world.users["office"]
    old = login(client, p)
    assert client.post(f"/api/v1/users/{world.office}/reset-password", headers=admin, json={"newPassword": NEW_PW}).status_code == 204
    assert client.post("/api/v1/auth/refresh", json={"refreshToken": old["refreshToken"]}).status_code == 401
    assert login(client, p, NEW_PW)["user"]["mustChangePassword"] is True
    assert client.post(f"/api/v1/users/{world.office}/reset-password", headers=admin, json={"newPassword": "short"}).status_code == 422


# ---- dashboard --------------------------------------------------------------------------------------------------------------------------------------------
def test_dashboard_reports_real_numbers_and_nothing_invented(client, world):
    admin, office, cust = H(client, world, "admin"), H(client, world, "office"), H(client, world, "cust_user1")
    world.stock(world.product, 9 * 5)  # five cases, then a product with less than two cases
    low = world.new_product()
    world.stock(low, 4)
    pending = world.new_product(approved=False)  # noqa: F841
    d = client.get("/api/v1/dashboard", headers=admin).json()
    assert d["products"]["total"] == osql("select count(*) from products")[0][0] and d["products"]["approved"] == osql("select count(*) from products where status = 'APPROVED'")[0][0]
    assert d["people"]["customers"] == osql("select count(*) from customers where status = 'ACTIVE'")[0][0]
    assert d["people"]["officeStaff"] == osql("select count(*) from users where role = 'OFFICE_STAFF' and status = 'ACTIVE'")[0][0]
    assert d["stock"]["godownPieces"] == osql("select coalesce(sum(b.quantity_pieces), 0) from stock_balances b join stock_locations l on l.id = b.stock_location_id where l.location_type = 'GODOWN'")[0][0]
    expected_low = osql("select count(*) from (select p.id from products p join product_packaging_options o on o.product_id = p.id and o.unit_code = 'CASE' and o.active "
                        "left join stock_balances b on b.product_id = p.id left join stock_locations l on l.id = b.stock_location_id and l.location_type = 'GODOWN' "
                        "where p.status = 'APPROVED' group by p.id, o.piece_quantity, p.low_stock_pieces having coalesce(sum(b.quantity_pieces) filter (where l.id is not null), 0) <= coalesce(p.low_stock_pieces, 10 * o.piece_quantity)) s")[0][0]
    assert d["stock"]["lowStockCount"] == expected_low and 1 <= len(d["stock"]["lowStock"]) <= 8
    assert d["stock"]["lowStockThresholdCases"] == 10   # the global default (5-20 cases); a product's own level overrides it
    assert d["approvals"]["products"] == osql("select count(*) from products where status = 'PENDING'")[0][0] and d["approvals"]["total"] >= 1
    assert d["sales"]["orders"] == osql("select count(*) from orders where status <> 'CANCELLED'")[0][0]
    assert isinstance(d["sales"]["invoicedTotal"], str) and isinstance(d["sales"]["collectedTotal"], str)  # money never a float
    assert isinstance(d["recentActivity"], list)
    o = client.get("/api/v1/dashboard", headers=office).json()
    assert o["recentActivity"] is None  # the audit trail is the administrator's
    assert client.get("/api/v1/dashboard", headers=cust).status_code == 403 and client.get("/api/v1/dashboard").status_code == 401


# ---- agency ---------------------------------------------------------------------------------------------------------------------------------------------------
def test_agency_owner_name_round_trip(client, world):
    from tests.test_api_access import PROFILE

    admin = H(client, world, "admin")
    r = client.put("/api/v1/agency/profile", headers=admin, json={**PROFILE, "ownerName": "M Kumar"})
    assert r.status_code == 200 and r.json()["ownerName"] == "M Kumar"
    assert client.get("/api/v1/agency/profile", headers=H(client, world, "office")).json()["ownerName"] == "M Kumar"
    for who in ("salesman", "cust_user1"):   # no Agency Profile for them; a salesman also gets what is printed on the receipt (address, phone, GSTIN)
        got = client.get("/api/v1/agency/profile", headers=H(client, world, who)).json()
        hidden = ("ownerName", "legalName", "email", "addressBlock") + (("gstin", "phone", "addressLine1") if who == "cust_user1" else ())
        assert all(got.get(k) is None for k in hidden), who
    assert client.put("/api/v1/agency/profile", headers=H(client, world, "office"), json={**PROFILE, "ownerName": "Hacker"}).status_code == 403
    assert client.put("/api/v1/agency/profile", headers=admin, json={k: v for k, v in PROFILE.items() if k != "ownerName"}).status_code == 422  # required


# ---- product images ---------------------------------------------------------------------------------------------------------------------------------------------
@pytest.fixture
def fake():
    f = Fake()
    app.dependency_overrides[get_storage] = lambda: f.storage
    yield f
    app.dependency_overrides.pop(get_storage, None)


def upload(client, fake, headers, name="a.png", size=2048, purpose="product_image"):
    r = client.post("/api/v1/files/upload-url", headers=headers, json={"purpose": purpose, "filename": name, "mimeType": "image/png", "sizeBytes": size})
    assert r.status_code == 201, r.text
    j = r.json()
    fake.objects[f"{j['bucket']}/{j['path']}"] = {"size": size, "content_type": "image/png"}
    fake.data[f"{j['bucket']}/{j['path']}"] = b"\x89PNG\r\n\x1a\n" + b"\0" * 32
    assert client.post(f"/api/v1/files/{j['fileId']}/confirm", headers=headers).status_code == 200
    return j["fileId"]


def test_product_image_upload_replace_preview_and_the_immediate_rule(client, world, fake):
    office, admin, cust = H(client, world, "office"), H(client, world, "admin"), H(client, world, "cust_user1")
    pending = client.post("/api/v1/products", headers=office, json=body(world)).json()["id"]
    f1 = upload(client, fake, office)
    assert client.put(f"/api/v1/products/{pending}/image", headers=office, json={"fileId": f1}).json()["imageFileId"] == f1  # a pending product: applied at once
    approved = str(world.product)
    f2 = upload(client, fake, office, "b.png")
    r = client.put(f"/api/v1/products/{approved}/image", headers=office, json={"fileId": f2})
    assert r.status_code == 200 and r.json()["imageFileId"] == f2 and r.json()["updateOutcome"]["pending"] == []  # the picture is one of the fields office staff change at once: no approval
    assert not [c for c in client.get("/api/v1/approvals", headers=admin).json()["changeRequests"] if c["productId"] == approved and "image_file_id" in c["proposedData"]]
    shown = client.get(f"/api/v1/products/{approved}", headers=cust).json()
    assert shown["imageFileId"] == f2
    url = client.get(f"/api/v1/files/{shown['imageFileId']}/download-url", headers=cust)  # shops see the picture through a signed URL
    assert url.status_code == 200 and url.json()["url"].startswith("https://")
    f3 = upload(client, fake, admin, "c.png")  # replacing: the administrator applies it directly
    assert client.put(f"/api/v1/products/{approved}/image", headers=admin, json={"fileId": f3}).json()["imageFileId"] == f3
    assert osql("select entity_type from file_assets where id = :i", i=f3)[0][0] == "product"
    assert client.put(f"/api/v1/products/{approved}/image", headers=cust, json={"fileId": f3}).status_code == 403
    logo = upload(client, fake, admin, "logo.png", purpose="agency_logo")
    assert client.put(f"/api/v1/products/{approved}/image", headers=admin, json={"fileId": logo}).json()["code"] == "INVALID_IMAGE"  # the agency logo is not a product picture
    assert client.put(f"/api/v1/products/{approved}/image", headers=admin, json={"fileId": str(uuid.uuid4())}).json()["code"] == "INVALID_IMAGE"
