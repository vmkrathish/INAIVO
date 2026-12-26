"""Inventory phase 1 on the disposable test database: inward + approval, vehicle loading, adjustments, ledger integrity, role boundaries.
Scenarios follow the specification: A (inward), B (vehicle loading), F (insufficient stock). Nothing here touches Supabase."""
import uuid

from tests.conftest import hdr, login, osql

API = "/api/v1/inventory"


def H(client, world, who):
    return hdr(login(client, world.users[who])["accessToken"])


def inward(client, world, who="office", cases=2, loose=3, product=None, **kw):
    body = {"items": [{"productId": str(product or world.product), "cases": cases, "loose": loose, "unitCost": 20}], **kw}
    return client.post(f"{API}/inwards", headers=H(client, world, who), json=body)


def bal(location, product):
    r = osql("select coalesce(sum(quantity_pieces), 0) from stock_balances where stock_location_id = :l and product_id = :p", l=location, p=product)
    return int(r[0][0])


def stocked(client, world, pieces=100):
    """Approve an inward through the API so the godown holds `pieces` of the world's product."""
    cases, loose = divmod(pieces, 9)
    r = inward(client, world, cases=cases, loose=loose)
    assert r.status_code == 201, r.text
    d = client.post(f"{API}/inwards/{r.json()['id']}/decision", headers=H(client, world, "admin"), json={"approve": True})
    assert d.status_code == 200, d.text
    assert bal(world.godown, world.product) == pieces


# ---- Scenario A: stock inward --------------------------------------------------------------------------------------------------------------------------------

def test_inward_is_pending_until_an_administrator_approves_once(client, world):
    r = inward(client, world, supplierInvoiceNumber="INV-77")
    assert r.status_code == 201, r.text
    d = r.json()
    assert d["status"] == "PENDING" and d["inwardNumber"].startswith("GRN-")
    assert d["items"][0]["totalPieces"] == 2 * 9 + 3 and d["items"][0]["cases"] == 2 and d["items"][0]["loosePieces"] == 3
    assert bal(world.godown, world.product) == 0  # nothing moves before approval

    assert client.post(f"{API}/inwards/{d['id']}/decision", headers=H(client, world, "office"), json={"approve": True}).status_code == 403  # office cannot approve
    ok = client.post(f"{API}/inwards/{d['id']}/decision", headers=H(client, world, "admin"), json={"approve": True})
    assert ok.status_code == 200 and ok.json()["status"] == "APPROVED"
    assert bal(world.godown, world.product) == 21
    again = client.post(f"{API}/inwards/{d['id']}/decision", headers=H(client, world, "admin"), json={"approve": True})
    assert again.status_code == 409 and bal(world.godown, world.product) == 21  # never double-posted
    assert osql("select count(*) from stock_movements where reference_id = :i and movement_type = 'INWARD_APPROVED'", i=d["id"])[0][0] == 1

    code = osql("select product_code from products where id = :p", p=world.product)[0][0]   # the stock list is paged: find this product by its own code, not by its position
    row = next(x for x in client.get(f"{API}/stock", params={"search": code}, headers=H(client, world, "office")).json()["items"] if x["productId"] == str(world.product))
    assert (row["cases"], row["loosePieces"], row["totalPieces"], row["status"]) == (2, 3, 21, "LOW")   # 21 pieces is 2.3 cases: at or below the default level (10 cases)
    assert row["lastMovementAt"] is not None
    assert "imageFileId" in row            # the stock row carries the product's existing picture reference (no second upload, no new bucket); null when it has none


def test_an_administrator_can_approve_the_inward_they_submitted_and_stock_is_added_once(client, world):
    r = inward(client, world, who="admin")
    assert r.status_code == 201
    iid = r.json()["id"]
    assert bal(world.godown, world.product) == 0
    ok = client.post(f"{API}/inwards/{iid}/decision", headers=H(client, world, "admin"), json={"approve": True})
    assert ok.status_code == 200 and ok.json()["status"] == "APPROVED", ok.text
    assert bal(world.godown, world.product) == 21
    again = client.post(f"{API}/inwards/{iid}/decision", headers=H(client, world, "admin"), json={"approve": True})
    assert again.status_code == 409 and bal(world.godown, world.product) == 21                         # no second approval, no second posting
    rej = client.post(f"{API}/inwards/{iid}/decision", headers=H(client, world, "admin"), json={"approve": False, "note": "late"})
    assert rej.status_code == 409 and bal(world.godown, world.product) == 21
    assert osql("select count(*) from stock_movements where reference_id = :i and movement_type = 'INWARD_APPROVED'", i=iid)[0][0] == 1
    assert osql("select count(*) from stock_approvals where stock_inward_id = :i", i=iid)[0][0] == 1
    d = client.get(f"{API}/inwards/{iid}", headers=H(client, world, "admin")).json()
    assert d["submittedBy"] == d["approvedBy"] == str(world.admin) and d["approvedAt"]                    # both identities recorded, even though it is one person
    audits = osql("select action, after_data from audit_logs where entity_id = :i and action in ('inventory.inward_submitted', 'inventory.stock_inward_approved') order by created_at", i=iid)
    assert [x[0] for x in audits] == ["inventory.inward_submitted", "inventory.stock_inward_approved"]
    assert "true" in str(audits[1][1]).lower() and str(world.admin) in str(audits[1][1])               # the approval is marked as a self-decision and names the submitter


def test_an_administrator_can_reject_their_own_inward_with_a_reason_and_nothing_is_posted(client, world):
    iid = inward(client, world, who="admin").json()["id"]
    r = client.post(f"{API}/inwards/{iid}/decision", headers=H(client, world, "admin"), json={"approve": False, "note": "Wrong goods"})
    assert r.status_code == 200 and r.json()["status"] == "REJECTED" and bal(world.godown, world.product) == 0


def test_other_roles_still_cannot_decide_an_inward_even_one_they_submitted(client, world):
    iid = inward(client, world, who="office").json()["id"]                                                # office staff may submit...
    for who in ("office", "salesman", "cust_user1"):
        for approve in (True, False):
            r = client.post(f"{API}/inwards/{iid}/decision", headers=H(client, world, who), json={"approve": approve, "note": "x"})
            assert r.status_code == 403, (who, approve)                                                   # ...but never decide
    assert bal(world.godown, world.product) == 0
    assert client.get(f"{API}/inwards/{iid}", headers=H(client, world, "admin")).json()["status"] == "PENDING"


def test_rejection_needs_a_reason_and_posts_nothing(client, world):
    iid = inward(client, world).json()["id"]
    assert client.post(f"{API}/inwards/{iid}/decision", headers=H(client, world, "admin"), json={"approve": False}).status_code == 400
    r = client.post(f"{API}/inwards/{iid}/decision", headers=H(client, world, "admin"), json={"approve": False, "note": "Wrong goods"})
    assert r.status_code == 200 and r.json()["status"] == "REJECTED" and bal(world.godown, world.product) == 0


def test_inward_validation(client, world):
    assert inward(client, world, cases=0, loose=0).status_code == 422
    assert client.post(f"{API}/inwards", headers=H(client, world, "office"), json={"items": []}).status_code == 422
    dup = {"items": [{"productId": str(world.product), "cases": 1}, {"productId": str(world.product), "loose": 2}]}
    assert client.post(f"{API}/inwards", headers=H(client, world, "office"), json=dup).status_code == 422
    pending = world.new_product(approved=False)
    assert inward(client, world, product=pending).status_code == 400  # only approved products hold stock
    assert inward(client, world, product=uuid.uuid4()).status_code == 400


def test_duplicate_supplier_invoice_is_refused(client, world):
    sup = osql("insert into suppliers (name) values (:n) returning id", n="Sup " + world.s)[0][0]
    assert inward(client, world, supplierId=str(sup), supplierInvoiceNumber="A-1").status_code == 201
    assert inward(client, world, supplierId=str(sup), supplierInvoiceNumber="a-1").status_code == 409


def test_multi_product_inward(client, world):
    p2 = world.new_product(per_case=12)
    body = {"items": [{"productId": str(world.product), "cases": 1}, {"productId": str(p2), "cases": 2, "loose": 5}]}
    r = client.post(f"{API}/inwards", headers=H(client, world, "office"), json=body)
    assert r.status_code == 201 and {i["totalPieces"] for i in r.json()["items"]} == {9, 29}
    client.post(f"{API}/inwards/{r.json()['id']}/decision", headers=H(client, world, "admin"), json={"approve": True})
    assert bal(world.godown, world.product) == 9 and bal(world.godown, p2) == 29


# ---- Scenario B: vehicle loading ------------------------------------------------------------------------------------------------------------------------------

def load(client, world, who, pieces_cases=1, loose=0, direction="LOAD"):
    return client.post(f"{API}/loads", headers=H(client, world, who), json={"vehicleId": str(world.vehicle), "direction": direction,
                                                                           "items": [{"productId": str(world.product), "cases": pieces_cases, "loose": loose}]})


def test_admin_load_moves_stock_godown_to_vehicle_and_salesman_sees_only_their_vehicle(client, world):
    stocked(client, world, 100)
    r = load(client, world, "admin", pieces_cases=2, loose=1)  # 19 pieces
    assert r.status_code == 201 and r.json()["status"] == "APPROVED", r.text
    assert bal(world.godown, world.product) == 81 and bal(world.vloc, world.product) == 19
    ms = osql("select movement_type, quantity_delta_pieces from stock_movements where reference_id = :i order by movement_type", i=r.json()["id"])
    assert {(m[0], m[1]) for m in ms} == {("VEHICLE_LOAD_OUT", -19), ("VEHICLE_LOAD_IN", 19)}

    mine = client.get(f"{API}/my-stock", headers=H(client, world, "salesman")).json()
    assert mine["vehicle"]["id"] == str(world.vehicle)
    item = next(x for x in mine["items"] if x["productId"] == str(world.product))
    assert (item["cases"], item["loosePieces"], item["totalPieces"], item["loadedPieces"], item["soldPieces"], item["remainingPieces"]) == (2, 1, 19, 19, 0, 19)
    assert client.get(f"{API}/stock", headers=H(client, world, "salesman")).status_code == 403  # the godown is not theirs to browse
    assert client.get(f"{API}/movements", headers=H(client, world, "salesman")).status_code == 403


def test_office_load_waits_for_admin_and_unload_returns_stock(client, world):
    stocked(client, world, 50)
    r = load(client, world, "office", pieces_cases=1)
    assert r.status_code == 201 and r.json()["status"] == "PENDING" and bal(world.vloc, world.product) == 0
    assert client.post(f"{API}/loads/{r.json()['id']}/decision", headers=H(client, world, "office"), json={"approve": True}).status_code == 403
    a = client.post(f"{API}/loads/{r.json()['id']}/decision", headers=H(client, world, "admin"), json={"approve": True})
    assert a.status_code == 200 and bal(world.vloc, world.product) == 9 and bal(world.godown, world.product) == 41
    assert client.post(f"{API}/loads/{r.json()['id']}/decision", headers=H(client, world, "admin"), json={"approve": True}).status_code == 409
    un = load(client, world, "admin", pieces_cases=0, loose=4, direction="UNLOAD")
    assert un.status_code == 201 and bal(world.vloc, world.product) == 5 and bal(world.godown, world.product) == 45


def test_load_needs_an_assigned_salesman_and_an_active_vehicle(client, world):
    stocked(client, world, 20)
    osql("update vehicle_assignments set assigned_to = now() where vehicle_id = :v", v=world.vehicle)
    assert load(client, world, "admin").status_code == 400


# ---- Scenario F: insufficient stock ---------------------------------------------------------------------------------------------------------------------------

def test_cannot_load_more_than_the_godown_holds_and_pending_requests_count(client, world):
    stocked(client, world, 20)
    over = load(client, world, "admin", pieces_cases=3)  # 27 > 20
    assert over.status_code == 409 and over.json()["code"] == "INSUFFICIENT_STOCK"
    assert bal(world.godown, world.product) == 20 and bal(world.vloc, world.product) == 0
    first = load(client, world, "office", pieces_cases=2)  # 18 pending
    assert first.status_code == 201
    second = load(client, world, "office", pieces_cases=1)  # 9 more would exceed what is left once the first is approved
    assert second.status_code == 409


def test_database_refuses_negative_stock_even_if_the_check_is_bypassed(client, world):
    stocked(client, world, 10)
    r = load(client, world, "office", pieces_cases=1)
    assert r.status_code == 201
    # a legitimate approved shortage drains the godown while the load request is still waiting: approving the load must then be refused
    sa = client.post(f"{API}/adjustments", headers=H(client, world, "office"), json={"locationId": str(world.godown), "productId": str(world.product), "kind": "SHORTAGE", "loose": 7, "reason": "Count short"})
    assert client.post(f"{API}/adjustments/{sa.json()['id']}/decision", headers=H(client, world, "admin"), json={"approve": True}).status_code == 200
    a = client.post(f"{API}/loads/{r.json()['id']}/decision", headers=H(client, world, "admin"), json={"approve": True})
    assert a.status_code == 409 and a.json()["code"] == "INSUFFICIENT_STOCK"
    assert bal(world.godown, world.product) == 3 and bal(world.vloc, world.product) == 0
    assert client.get(f"{API}/loads/{r.json()['id']}", headers=H(client, world, "admin")).json()["status"] == "PENDING"


# ---- adjustments, damage, shortage ---------------------------------------------------------------------------------------------------------------------------

def test_damage_adjustment_is_approved_once_and_hits_the_ledger(client, world):
    stocked(client, world, 30)
    r = client.post(f"{API}/adjustments", headers=H(client, world, "office"),
                    json={"locationId": str(world.godown), "productId": str(world.product), "kind": "DAMAGE", "cases": 0, "loose": 4, "reason": "Water damage"})
    assert r.status_code == 201 and r.json()["status"] == "PENDING" and bal(world.godown, world.product) == 30
    aid = r.json()["id"]
    assert client.post(f"{API}/adjustments/{aid}/decision", headers=H(client, world, "office"), json={"approve": True}).status_code == 403
    assert client.post(f"{API}/adjustments/{aid}/decision", headers=H(client, world, "admin"), json={"approve": True}).status_code == 200
    assert bal(world.godown, world.product) == 26
    assert client.post(f"{API}/adjustments/{aid}/decision", headers=H(client, world, "admin"), json={"approve": True}).status_code == 409
    assert bal(world.godown, world.product) == 26
    mv = client.get(f"{API}/movements", params={"type": "DAMAGE_WRITE_OFF"}, headers=H(client, world, "admin")).json()
    assert mv["total"] == 1 and mv["items"][0]["quantityDeltaPieces"] == -4


def test_cannot_remove_more_than_exists(client, world):
    stocked(client, world, 5)
    r = client.post(f"{API}/adjustments", headers=H(client, world, "office"),
                    json={"locationId": str(world.godown), "productId": str(world.product), "kind": "SHORTAGE", "cases": 1, "loose": 0, "reason": "Count short"})
    assert r.status_code == 409


# ---- ledger integrity, reports, availability -------------------------------------------------------------------------------------------------------------------

def test_ledger_and_balances_reconcile_after_a_mixed_day(client, world):
    stocked(client, world, 60)
    load(client, world, "admin", pieces_cases=2)
    client.post(f"{API}/adjustments", headers=H(client, world, "office"), json={"locationId": str(world.godown), "productId": str(world.product), "kind": "DAMAGE", "loose": 2, "reason": "Broken"})
    aid = client.get(f"{API}/adjustments", params={"status": "PENDING"}, headers=H(client, world, "admin")).json()["items"][0]["id"]
    client.post(f"{API}/adjustments/{aid}/decision", headers=H(client, world, "admin"), json={"approve": True})
    rec = client.get(f"{API}/reconciliation", headers=H(client, world, "admin")).json()
    mine = {str(world.godown), str(world.vloc)}
    assert rec["checked"] > 0 and not [m for m in rec["mismatches"] if m["locationId"] in mine]
    assert client.get(f"{API}/reconciliation", headers=H(client, world, "office")).status_code == 403
    rows = client.get(f"{API}/reports/products", headers=H(client, world, "office")).json()
    row = next(x for x in rows if x["productId"] == str(world.product))
    assert (row["godownPieces"], row["vehiclePieces"], row["totalPieces"], row["damagedPieces"]) == (40, 18, 58, 2)
    sm = client.get(f"{API}/reports/salesmen", headers=H(client, world, "admin")).json()
    mine = next(x for x in sm if x["vehicleId"] == str(world.vehicle))
    assert mine["salesmanName"] == "Sales User" and mine["heldPieces"] == 18 and mine["loadedPieces"] == 18


def test_ledger_cannot_be_edited_or_forged_by_the_application_role(client, world):
    from tests.conftest import app_conn, run
    from sqlalchemy.exc import DBAPIError
    stocked(client, world, 10)
    for sql in ("update stock_movements set quantity_delta_pieces = 999", "delete from stock_movements",
                f"update stock_balances set quantity_pieces = 999 where product_id = '{world.product}'",
                f"insert into stock_movements (product_id, stock_location_id, movement_type, quantity_delta_pieces, reference_type, created_by) values ('{world.product}', '{world.godown}', 'INWARD_APPROVED', 50, 'X', '{world.admin}')",
                f"insert into stock_movements (product_id, stock_location_id, movement_type, quantity_delta_pieces, reference_type, created_by) values ('{world.product}', '{world.godown}', 'CORRECTION_ADD', 50, 'X', '{world.admin}')"):
        with app_conn(**world.admin_ctx()) as c:
            try:
                run(c, sql)
                raise AssertionError(f"should have been refused: {sql}")
            except DBAPIError:
                pass
    assert bal(world.godown, world.product) == 10


def test_customer_sees_availability_only_and_no_inventory_endpoints(client, world):
    cust = hdr(login(client, world.users["cust_user1"])["accessToken"])
    r = client.get(f"{API}/availability", headers=cust)
    assert r.status_code == 200
    mine = next(x for x in r.json() if x["productId"] == str(world.product))
    assert mine == {"productId": str(world.product), "status": "OUT_OF_STOCK"}
    stocked(client, world, 12)
    after = next(x for x in client.get(f"{API}/availability", headers=cust).json() if x["productId"] == str(world.product))
    assert after == {"productId": str(world.product), "status": "AVAILABLE"}  # status only: no quantity, cost or location key exists
    for path in ("/stock", "/movements", "/inwards", "/vehicles", "/loads", "/adjustments", "/reports/products", "/my-stock", "/reconciliation", "/locations"):
        assert client.get(API + path, headers=cust).status_code == 403, path
    assert client.post(f"{API}/inwards", headers=cust, json={"items": [{"productId": str(world.product), "cases": 1}]}).status_code == 403


def test_salesman_cannot_use_staff_inventory_endpoints(client, world):
    sm = H(client, world, "salesman")
    assert client.post(f"{API}/inwards", headers=sm, json={"items": [{"productId": str(world.product), "cases": 1}]}).status_code == 403
    assert client.post(f"{API}/loads", headers=sm, json={"vehicleId": str(world.vehicle), "items": [{"productId": str(world.product), "cases": 1}]}).status_code == 403
    assert client.post(f"{API}/inwards/{uuid.uuid4()}/decision", headers=sm, json={"approve": True}).status_code == 403
    assert client.get(f"{API}/inwards", headers=sm).status_code == 403


def test_unauthenticated_access_is_refused(client):
    assert client.get(f"{API}/stock").status_code == 401
    assert client.get(f"{API}/availability").status_code == 401


def test_vehicle_management_is_admin_only_and_assignment_rules(client, world):
    adm, off = H(client, world, "admin"), H(client, world, "office")
    r = client.post(f"{API}/vehicles", headers=adm, json={"registrationNumber": "tn 99 zz 1234", "vehicleName": "Van 2"})
    assert r.status_code == 201 and r.json()["registrationNumber"] == "TN 99 ZZ 1234" and r.json()["locationId"]
    assert client.post(f"{API}/vehicles", headers=adm, json={"registrationNumber": "TN 99 ZZ 1234", "vehicleName": "Dup"}).status_code == 409
    assert client.post(f"{API}/vehicles", headers=off, json={"registrationNumber": "TN 11 AA 1", "vehicleName": "X"}).status_code == 403
    vid = r.json()["id"]
    assert client.put(f"{API}/vehicles/{vid}/salesman", headers=adm, json={"salesmanId": str(world.salesman)}).status_code == 200  # one salesman may work several vehicles
    assert client.put(f"{API}/vehicles/{vid}/salesman", headers=adm, json={"salesmanId": str(world.office)}).status_code == 400  # not a salesman
    assert client.get(f"{API}/vehicles", headers=off).status_code == 200


def test_stock_status_and_low_threshold(client, world):
    stocked(client, world, 50)
    adm = H(client, world, "admin")
    code = osql("select product_code from products where id = :p", p=world.product)[0][0]   # the test database keeps every product from earlier runs, so look this one up by its own code
    def status():
        return next(x for x in client.get(f"{API}/stock", params={"search": code}, headers=adm).json()["items"] if x["productId"] == str(world.product))["status"]
    assert status() == "LOW"  # 50 pieces = 5.5 cases: at or below the DEFAULT level of 10 cases (no product level set)
    assert client.put(f"{API}/products/{world.product}/low-stock", headers=adm, json={"cases": 1, "loose": 0}).status_code == 204
    assert status() == "IN_STOCK"  # the product's own level (1 case = 9) now overrides the default: 50 > 9
    assert client.put(f"{API}/products/{world.product}/low-stock", headers=adm, json={"pieces": 60}).status_code == 204
    assert status() == "LOW"
    flt = client.get(f"{API}/stock", params={"status": "LOW", "search": code}, headers=adm).json()
    assert any(x["productId"] == str(world.product) for x in flt["items"]) and flt["summary"]["low"] >= 1


def test_godown_stock_is_available_category_wise_with_search_filter_and_matching_quantities(client, world):
    stocked(client, world, 50)
    adm = H(client, world, "admin")
    code = osql("select product_code from products where id = :p", p=world.product)[0][0]
    body = client.get(f"{API}/stock", params={"search": code}, headers=adm).json()
    row = next(x for x in body["items"] if x["productId"] == str(world.product))
    cat = osql("select c.id, c.name from products p join categories c on c.id = p.category_id where p.id = :p", p=world.product)[0]
    assert row["categoryId"] == str(cat[0]) and row["category"] == cat[1] and row["totalPieces"] == 50
    group = next(c for c in body["categories"] if c["id"] == str(cat[0]))
    assert group["name"] == cat[1] and group["totalPieces"] == sum(x["totalPieces"] for x in body["items"] if x["categoryId"] == str(cat[0]))
    assert group["products"] == sum(1 for x in body["items"] if x["categoryId"] == str(cat[0]))
    only = client.get(f"{API}/stock", params={"categoryId": str(cat[0])}, headers=adm).json()
    assert only["items"] and all(x["categoryId"] == str(cat[0]) for x in only["items"]) and {c["id"] for c in only["categories"]} == {c["id"] for c in client.get(f"{API}/stock", headers=adm).json()["categories"]}
    assert client.get(f"{API}/stock", params={"categoryId": str(uuid.uuid4())}, headers=adm).json()["items"] == []
    found = False   # the category name is searchable (the test database keeps products from earlier runs, so walk the pages instead of assuming the first one)
    for offset in range(0, 5000, 200):
        page = client.get(f"{API}/stock", params={"search": cat[1], "limit": 200, "offset": offset}, headers=adm).json()["items"]
        if any(x["productId"] == str(world.product) for x in page):
            found = True
            break
        if len(page) < 200:
            break
    assert found
    for who in ("office", "salesman"):    # read access follows the existing inventory permission
        assert client.get(f"{API}/stock", headers=H(client, world, who)).status_code in (200, 403)


# ---- suppliers: demo names hidden, supplier added from the inward form ---------------------------------------------------------------------------------------
# (stock inwards are never deleted, so these tests use unique names and leave their rows in the throw-away test database)
def test_demo_suppliers_are_never_offered_or_shown_but_real_ones_are(client, world):
    from uuid import uuid4
    tag = uuid4().hex[:8]
    demo = osql("insert into suppliers (name) values (:n) returning id", n=f"[DEMO] Supplier A {tag}")[0][0]
    real = osql("insert into suppliers (name) values (:n) returning id", n=f"Real Beverages {tag}")[0][0]
    names = [x["name"] for x in client.get(f"{API}/suppliers", headers=H(client, world, "office")).json()]
    assert f"Real Beverages {tag}" in names and not any(n.startswith("[DEMO]") for n in names)
    # an inward already recorded against a demo supplier shows no supplier name, and a demo supplier cannot be chosen for a new inward
    assert inward(client, world, who="office", supplierId=str(demo)).status_code == 400
    old = osql("insert into stock_inwards (inward_number, supplier_id, destination_location_id, submitted_by) values (:n, :s, :g, :u) returning id", n=f"GRN-DEMO-{tag}", s=demo, g=world.godown, u=world.admin)[0][0]
    assert client.get(f"{API}/inwards/{old}", headers=H(client, world, "admin")).json()["supplier"] is None
    assert all(not (x["supplier"] or "").startswith("[DEMO]") for x in client.get(f"{API}/inwards", headers=H(client, world, "admin")).json()["items"])
    assert inward(client, world, who="office", supplierId=str(real)).status_code == 201


def test_a_supplier_can_be_added_from_the_inward_form_and_used_at_once(client, world):
    from uuid import uuid4
    tag = uuid4().hex[:8]
    r = client.post(f"{API}/suppliers", headers=H(client, world, "office"), json={"name": f"  Fresh   Cola {tag} "})
    assert r.status_code == 201, r.text
    sid = r.json()["id"]; assert r.json()["name"] == f"Fresh Cola {tag}"
    assert sid in [x["id"] for x in client.get(f"{API}/suppliers", headers=H(client, world, "admin")).json()]
    assert inward(client, world, who="office", supplierId=sid).status_code == 201
    assert osql("select count(*) from audit_logs where action = 'inventory.supplier_created' and entity_id = :i", i=sid)[0][0] == 1
    dup = client.post(f"{API}/suppliers", headers=H(client, world, "admin"), json={"name": f"fresh COLA   {tag}"})       # same name, other case and spacing
    assert dup.status_code == 409
    assert osql("select count(*) from suppliers where lower(name) = lower(:n)", n=f"Fresh Cola {tag}")[0][0] == 1


def test_supplier_validation_and_who_may_add_one(client, world):
    for who in ("salesman", "cust_user1"):
        assert client.post(f"{API}/suppliers", headers=H(client, world, who), json={"name": "Nope Traders"}).status_code == 403
    h = H(client, world, "office")
    assert client.post(f"{API}/suppliers", headers=h, json={"name": "A"}).status_code in (400, 422)
    assert client.post(f"{API}/suppliers", headers=h, json={"name": "[DEMO] Supplier C"}).status_code == 400
    assert client.post(f"{API}/suppliers", headers=h, json={"name": "Valid Name Co", "gstin": "123"}).status_code == 400
    assert osql("select count(*) from suppliers where name in ('Nope Traders', 'Valid Name Co')")[0][0] == 0
