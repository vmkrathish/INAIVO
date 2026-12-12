"""Field-level product approval (0036): administrators change everything at once; office staff change name, HSN code and image at once and send every other
field (and every price / packaging change) to an administrator while the approved values stay in force; salesmen and customers can do none of it.
Each rule is tested through the API and, where the rule must not depend on the API, directly against the database as the restricted runtime role."""
import uuid

import pytest
from sqlalchemy.exc import DBAPIError

from app.services import products as P
from tests.conftest import app_conn, osql, run
from tests.test_admin_features import H, fake, mapped_brand, upload  # noqa: F401  (the fake storage fixture is shared)

PENDING_TEXT = "Your product changes have been submitted for Admin approval. The existing approved product information will remain active until the changes are approved."


def approvals(client, admin, pid):
    return [c for c in client.get("/api/v1/approvals", headers=admin).json()["changeRequests"] if c["productId"] == str(pid)]


def notes(user_id):
    return [dict(title=r[0], body=r[1], kind=r[2]) for r in osql("select title, body, notification_type from notifications where recipient_user_id = :u order by created_at", u=user_id)]


# ---- the classification ---------------------------------------------------------------------------------------------------------------------------
def test_every_editable_field_is_classified():
    assert set(P.FIELDS) == P.STAFF_IMMEDIATE | P.STAFF_NEEDS_APPROVAL and not (P.STAFF_IMMEDIATE & P.STAFF_NEEDS_APPROVAL)
    assert P.STAFF_IMMEDIATE == {"name", "hsn_code", "image_file_id"}


# ---- administrator: everything now ---------------------------------------------------------------------------------------------------------------
def test_admin_changes_every_field_immediately_without_a_request(client, world):
    admin, pid = H(client, world, "admin"), str(world.product)
    brand = mapped_brand(world)
    r = client.patch(f"/api/v1/products/{pid}", headers=admin, json={"name": "Admin name", "hsnCode": "22021090", "description": "Admin text", "barcode": "8901234567890", "brandId": brand})
    j = r.json()
    assert r.status_code == 200 and j["name"] == "Admin name" and j["hsnCode"] == "22021090" and j["description"] == "Admin text" and j["barcode"] == "8901234567890" and j["brandId"] == brand
    assert j["updateOutcome"]["pending"] == [] and {"name", "hsn_code", "description", "barcode", "brand_id"} <= set(j["updateOutcome"]["applied"])
    assert approvals(client, admin, pid) == []
    pk = client.put(f"/api/v1/products/{pid}/packaging", headers=admin, json={"piecesPerCase": 12, "halfCasePieces": 6, "quarterCasePieces": 3})
    assert pk.status_code == 200 and pk.json()["packaging"]["piecesPerCase"] == 12 and approvals(client, admin, pid) == []


# ---- office staff: the three immediate fields -------------------------------------------------------------------------------------------------------
def test_office_changes_name_hsn_and_image_immediately_with_no_request(client, world, fake):
    office, admin, cust = H(client, world, "office"), H(client, world, "admin"), H(client, world, "cust_user1")
    pid = str(world.product)
    r = client.patch(f"/api/v1/products/{pid}", headers=office, json={"name": "Office name", "hsnCode": "220210"})
    assert r.status_code == 200 and r.json()["name"] == "Office name" and r.json()["hsnCode"] == "220210"
    assert r.json()["updateOutcome"] == {"applied": ["hsn_code", "name"], "pending": [], "requestId": None, "message": None}
    assert client.get(f"/api/v1/products/{pid}", headers=cust).json()["name"] == "Office name"    # effective for everyone at once
    f = upload(client, fake, office)
    assert client.put(f"/api/v1/products/{pid}/image", headers=office, json={"fileId": f}).json()["imageFileId"] == f
    assert approvals(client, admin, pid) == []
    log = osql("select after_data from audit_logs where entity_id = :p and action = 'product.updated' order by created_at desc limit 1", p=world.product)[0][0]
    assert log["before"] and log["after"]    # old and new values are kept
    assert client.patch(f"/api/v1/products/{pid}", headers=office, json={"hsnCode": "12"}).status_code == 422    # existing validation still applies


# ---- office staff: protected fields, and mixed submissions -----------------------------------------------------------------------------------------
def test_mixed_submission_saves_the_allowed_fields_and_queues_the_rest(client, world):
    office, admin, cust = H(client, world, "office"), H(client, world, "admin"), H(client, world, "cust_user1")
    pid, brand = str(world.product), mapped_brand(world)
    before = client.get(f"/api/v1/products/{pid}", headers=admin).json()
    r = client.patch(f"/api/v1/products/{pid}", headers=office, json={"name": "Mixed name", "hsnCode": "22021090", "description": "Wanted text", "brandId": brand})
    j = r.json()
    assert r.status_code == 202 and j["name"] == "Mixed name" and j["hsnCode"] == "22021090"              # permitted fields: saved now
    assert j["description"] == before["description"] and j["brandId"] == before["brandId"]             # approval-required fields: still the approved values
    assert j["updateOutcome"]["applied"] == ["hsn_code", "name"] and j["updateOutcome"]["pending"] == ["brand_id", "description"] and j["updateOutcome"]["message"] == PENDING_TEXT
    seen = client.get(f"/api/v1/products/{pid}", headers=cust).json()
    assert seen["name"] == "Mixed name" and seen["description"] == before["description"] and seen["brandId"] == before["brandId"]   # everyone else keeps the approved information
    [cr] = approvals(client, admin, pid)
    assert cr["requestType"] == "Product Modification" and cr["status"] == "PENDING" and cr["requestedByName"] == "Office User" and cr["productCode"]
    assert set(cr["proposedData"]) == {"description", "brand_id"} and "_base" not in cr["proposedData"]          # the internal snapshot is not exposed
    fields = {c["field"]: c for c in cr["changes"]}
    assert fields["description"]["requested"] == "Wanted text" and fields["brand_id"]["requested"] == f"Brand {world.s}" and "manufacturer_id" in fields and "category_id" not in fields   # the brand brings its manufacturer; the category is not part of a brand request
    assert not cr["conflict"] and not any(c["conflict"] for c in cr["changes"])
    # a repeat of the same request is not a second request
    client.patch(f"/api/v1/products/{pid}", headers=office, json={"description": "Wanted text", "brandId": brand})
    assert len(approvals(client, admin, pid)) == 1
    # approval applies exactly the requested fields, and the brand brings its category and manufacturer
    assert client.post(f"/api/v1/change-requests/{cr['id']}/approve", headers=admin).status_code == 204
    done = client.get(f"/api/v1/products/{pid}", headers=admin).json()
    assert done["description"] == "Wanted text" and done["brandId"] == brand and done["name"] == "Mixed name" and done["manufacturer"] == f"Maker {world.s}"
    row = osql("select status::text, reviewed_by, reviewed_at is not null from product_change_requests where id = :i", i=cr["id"])[0]
    assert row[0] == "APPROVED" and str(row[1]) == str(world.admin) and row[2] is True
    log = osql("select after_data from audit_logs where action = 'product.change_approved' and entity_id = :p order by created_at desc limit 1", p=world.product)[0][0]
    assert log["before"]["description"] == before["description"] and log["after"]["description"] == "Wanted text" and log["conflict_acknowledged"] is False


def test_rejecting_keeps_the_approved_values_and_tells_the_requester(client, world):
    office, admin = H(client, world, "office"), H(client, world, "admin")
    pid = str(world.product)
    client.patch(f"/api/v1/products/{pid}", headers=office, json={"barcode": "1111111111111"})
    [cr] = approvals(client, admin, pid)
    assert client.post(f"/api/v1/change-requests/{cr['id']}/reject", headers=admin, json={"reason": "Wrong barcode"}).status_code == 204
    assert client.get(f"/api/v1/products/{pid}", headers=admin).json()["barcode"] is None
    row = osql("select status::text, reviewed_by, reviewed_at is not null, review_note from product_change_requests where id = :i", i=cr["id"])[0]
    assert row[0] == "REJECTED" and str(row[1]) == str(world.admin) and row[2] and row[3] == "Wrong barcode"
    assert any(n["kind"] == "PRODUCT_CHANGE_REJECTED" and "Wrong barcode" in n["body"] for n in notes(world.office))
    assert client.post(f"/api/v1/change-requests/{cr['id']}/approve", headers=admin).status_code == 409           # decided once: no second decision
    client.patch(f"/api/v1/products/{pid}", headers=office, json={"barcode": "2222222222222"})                    # the reason is optional
    [cr2] = approvals(client, admin, pid)
    assert client.post(f"/api/v1/change-requests/{cr2['id']}/reject", headers=admin).status_code == 204


def test_the_administrator_and_the_requester_are_notified(client, world):
    office, admin = H(client, world, "office"), H(client, world, "admin")
    pid = str(world.product)
    client.patch(f"/api/v1/products/{pid}", headers=office, json={"description": "Please change"})
    assert any(n["kind"] == "PRODUCT_CHANGE_REQUESTED" for n in notes(world.admin))
    mine = client.get("/api/v1/notifications", headers=office).json()
    assert mine["unread"] >= 1 and any(i["kind"] == "PRODUCT_CHANGE_SUBMITTED" for i in mine["items"])
    [cr] = approvals(client, admin, pid)
    client.post(f"/api/v1/change-requests/{cr['id']}/approve", headers=admin)
    assert any(n["kind"] == "PRODUCT_CHANGE_APPROVED" for n in notes(world.office))
    # a person reads and clears only their own
    n_id = client.get("/api/v1/notifications", headers=office).json()["items"][0]["id"]
    assert client.post(f"/api/v1/notifications/{n_id}/read", headers=admin).status_code == 204                    # someone else's: nothing happens
    assert osql("select read_at is null from notifications where id = :i", i=n_id)[0][0] is True
    assert client.post(f"/api/v1/notifications/{n_id}/read", headers=office).status_code == 204
    assert osql("select read_at is null from notifications where id = :i", i=n_id)[0][0] is False
    assert client.post("/api/v1/notifications/read-all", headers=office).status_code == 204
    assert client.get("/api/v1/notifications", headers=office).json()["unread"] == 0


# ---- concurrent edits ---------------------------------------------------------------------------------------------------------------------------
def test_a_stale_request_is_flagged_and_cannot_overwrite_silently(client, world):
    office, admin = H(client, world, "office"), H(client, world, "admin")
    pid = str(world.product)
    client.patch(f"/api/v1/products/{pid}", headers=admin, json={"description": "Version A"})
    client.patch(f"/api/v1/products/{pid}", headers=office, json={"description": "Version from office"})
    client.patch(f"/api/v1/products/{pid}", headers=admin, json={"description": "Version B (admin moved on)"})
    [cr] = approvals(client, admin, pid)
    assert cr["conflict"] is True and [c["conflict"] for c in cr["changes"] if c["field"] == "description"] == [True]
    assert cr["changes"][0]["current"] == "Version B (admin moved on)"
    blocked = client.post(f"/api/v1/change-requests/{cr['id']}/approve", headers=admin)
    assert blocked.status_code == 409 and blocked.json()["code"] == "STALE_REQUEST"
    assert client.get(f"/api/v1/products/{pid}", headers=admin).json()["description"] == "Version B (admin moved on)"
    ok = client.post(f"/api/v1/change-requests/{cr['id']}/approve", headers=admin, json={"acknowledgeConflict": True})
    assert ok.status_code == 204 and client.get(f"/api/v1/products/{pid}", headers=admin).json()["description"] == "Version from office"
    assert osql("select after_data from audit_logs where action = 'product.change_approved' and entity_id = :p order by created_at desc limit 1", p=world.product)[0][0]["conflict_acknowledged"] is True


def test_a_stale_request_can_still_be_rejected(client, world):
    office, admin = H(client, world, "office"), H(client, world, "admin")
    pid = str(world.product)
    client.patch(f"/api/v1/products/{pid}", headers=office, json={"description": "Mine"})
    client.patch(f"/api/v1/products/{pid}", headers=admin, json={"description": "Theirs"})
    [cr] = approvals(client, admin, pid)
    assert client.post(f"/api/v1/change-requests/{cr['id']}/reject", headers=admin, json={"reason": "Out of date"}).status_code == 204
    assert client.get(f"/api/v1/products/{pid}", headers=admin).json()["description"] == "Theirs"


# ---- packaging and prices ------------------------------------------------------------------------------------------------------------------------
def test_packaging_changes_by_office_wait_for_approval(client, world):
    office, admin = H(client, world, "office"), H(client, world, "admin")
    pid = str(world.product)
    before = client.get(f"/api/v1/products/{pid}", headers=admin).json()["packaging"]
    r = client.put(f"/api/v1/products/{pid}/packaging", headers=office, json={"piecesPerCase": 24, "halfCasePieces": 12, "quarterCasePieces": 6})
    assert r.status_code == 202 and r.json()["packaging"] == before and r.json()["updateOutcome"]["pending"] == ["packaging"]
    [cr] = approvals(client, admin, pid)
    [c] = [c for c in cr["changes"] if c["field"] == "packaging"]
    assert "24 pieces per case" in c["requested"] and "9 pieces per case" in c["current"]
    assert client.put(f"/api/v1/products/{pid}/packaging", headers=office, json={"piecesPerCase": 9, "halfCasePieces": 5, "quarterCasePieces": 3}).json()["code"] == "NOTHING_TO_CHANGE"
    assert client.post(f"/api/v1/change-requests/{cr['id']}/approve", headers=admin).status_code == 204
    now = client.get(f"/api/v1/products/{pid}", headers=admin).json()["packaging"]
    assert now["piecesPerCase"] == 24 and now["halfCasePieces"] == 12 and now["quarterCasePieces"] == 6


def test_a_price_change_by_office_never_replaces_the_approved_price_until_approved(client, world):
    office, admin, cust = H(client, world, "office"), H(client, world, "admin"), H(client, world, "cust_user1")
    pid = str(world.product)
    assert client.get(f"/api/v1/products/{pid}", headers=cust).json()["retailerCasePrice"] == "300.00"
    r = client.post(f"/api/v1/products/{pid}/prices", headers=office, json={"pieceMrp": "50", "retailerCasePrice": "420"})
    assert r.status_code == 201
    for who in (office, admin, cust):                                                                         # every workflow keeps the approved price
        assert client.get(f"/api/v1/products/{pid}", headers=who).json()["retailerCasePrice"] == "300.00"
    assert osql("select count(*) from product_prices where product_id = :p and approval_status = 'APPROVED' and effective_to is null", p=world.product)[0][0] == 1
    [pr] = [p for p in client.get("/api/v1/approvals", headers=admin).json()["prices"] if p["productId"] == pid]
    assert pr["requestType"] == "Price Change" and pr["retailerCasePrice"] == "420.00" and pr["currentRetailerCasePrice"] == "300.00" and pr["createdByName"] == "Office User"
    assert any(n["kind"] == "PRICE_CHANGE_REQUESTED" for n in notes(world.admin))
    assert client.post(f"/api/v1/prices/{pr['id']}/approve", headers=office).status_code == 403
    assert client.post(f"/api/v1/prices/{pr['id']}/approve", headers=admin).status_code == 204
    assert client.get(f"/api/v1/products/{pid}", headers=cust).json()["retailerCasePrice"] == "420.00"
    hist = client.get(f"/api/v1/products/{pid}/prices", headers=admin).json()
    assert {h["retailerCasePrice"] for h in hist} >= {"300.00", "420.00"}                                    # the old price stays in history
    assert any(n["kind"] == "PRICE_CHANGE_APPROVED" for n in notes(world.office))
    log = osql("select after_data from audit_logs where action = 'price.approved' and entity_id = :p order by created_at desc limit 1", p=world.product)[0][0]
    assert log["previous"]["retailer"] == "300.00" and log["requested"]["retailer"] == "420.00"


def test_a_rejected_price_changes_nothing_and_the_reason_is_optional(client, world):
    office, admin = H(client, world, "office"), H(client, world, "admin")
    pid = str(world.product)
    client.post(f"/api/v1/products/{pid}/prices", headers=office, json={"pieceMrp": "50", "retailerCasePrice": "450"})
    [pr] = [p for p in client.get("/api/v1/approvals", headers=admin).json()["prices"] if p["productId"] == pid]
    assert client.post(f"/api/v1/prices/{pr['id']}/reject", headers=admin, json={"reason": "Too high"}).status_code == 204
    assert client.get(f"/api/v1/products/{pid}", headers=admin).json()["retailerCasePrice"] == "300.00"
    assert any(n["kind"] == "PRICE_CHANGE_REJECTED" and "Too high" in n["body"] for n in notes(world.office))
    client.post(f"/api/v1/products/{pid}/prices", headers=office, json={"pieceMrp": "50", "retailerCasePrice": "440"})
    [pr2] = [p for p in client.get("/api/v1/approvals", headers=admin).json()["prices"] if p["productId"] == pid]
    assert client.post(f"/api/v1/prices/{pr2['id']}/reject", headers=admin).status_code == 204


# ---- salesman and customer: nothing ---------------------------------------------------------------------------------------------------------------
@pytest.mark.parametrize("who", ["salesman", "cust_user1"])
def test_salesman_and_customer_cannot_edit_price_or_request_anything(client, world, fake, who):
    h, admin = H(client, world, who), H(client, world, "admin")
    pid = str(world.product)
    f = upload(client, fake, admin, "x.png")
    calls = [client.patch(f"/api/v1/products/{pid}", headers=h, json={"name": "Hacked"}),
             client.patch(f"/api/v1/products/{pid}", headers=h, json={"description": "Hacked"}),
             client.put(f"/api/v1/products/{pid}/packaging", headers=h, json={"piecesPerCase": 3}),
             client.put(f"/api/v1/products/{pid}/image", headers=h, json={"fileId": f}),
             client.post(f"/api/v1/products/{pid}/prices", headers=h, json={"pieceMrp": "1", "retailerCasePrice": "1"}),
             client.put(f"/api/v1/products/{pid}/pricing", headers=h, json={"piecesPerCase": 9, "pieceMrp": "1", "retailerCasePrice": "1"}),
             client.post("/api/v1/products", headers=h, json={"productCode": "X1", "name": "X"}),
             client.get("/api/v1/approvals", headers=h),
             client.post(f"/api/v1/change-requests/{uuid.uuid4()}/approve", headers=h),
             client.post(f"/api/v1/change-requests/{uuid.uuid4()}/reject", headers=h),
             client.post(f"/api/v1/prices/{uuid.uuid4()}/approve", headers=h)]
    assert [c.status_code for c in calls] == [403] * len(calls)
    assert client.get(f"/api/v1/products/{pid}", headers=admin).json()["name"] == "Sample product"
    assert osql("select count(*) from product_change_requests where product_id = :p", p=world.product)[0][0] == 0


# ---- the database enforces it too (no API in between) --------------------------------------------------------------------------------------------
def test_database_lets_office_staff_change_only_name_hsn_and_image_on_an_approved_product(world):
    with app_conn(user_id=world.office, role="OFFICE_STAFF") as c:
        run(c, "update products set name = 'Direct name', hsn_code = '2202', updated_by = :u where id = :p", p=world.product, u=world.office)
        for column, value in (("description", "'x'"), ("barcode", "'123'"), ("tax_rate", "12"), ("status", "'INACTIVE'"), ("product_code", "'HACK'")):
            with pytest.raises(DBAPIError, match="only the name, HSN code and image"):
                run(c, f"update products set {column} = {value} where id = :p", p=world.product)
            c.rollback()
            run(c, "select set_config('app.user_id', :u, true), set_config('app.role', 'OFFICE_STAFF', true)", u=str(world.office))
        with pytest.raises(DBAPIError):
            run(c, "update products set brand_id = :b where id = :p", p=world.product, b=mapped_brand(world))
        c.rollback()
    assert osql("select name from products where id = :p", p=world.product)[0][0] == "Sample product"          # nothing above was kept


def test_database_refuses_status_or_decision_changes_by_office_and_every_other_role(world):
    pid = world.product
    rid = osql("insert into product_change_requests (product_id, request_type, proposed_data, requested_by) values (:p, 'PRODUCT_UPDATE', '{\"description\": \"x\"}', :u) returning id", p=pid, u=world.office)[0][0]
    for role, uid in (("OFFICE_STAFF", world.office), ("SALESMAN", world.salesman), ("CUSTOMER", world.cust_user1)):
        with app_conn(user_id=uid, role=role, commit=True) as c:      # row-level security hides the request from every update: nothing is changed, not even the text
            run(c, "update product_change_requests set status = 'APPROVED', reviewed_by = :u where id = :i", u=uid, i=rid)
            run(c, "update product_change_requests set proposed_data = '{\"description\": \"tampered\"}' where id = :i", i=rid)
        assert osql("select status::text, proposed_data ->> 'description' from product_change_requests where id = :i", i=rid)[0] == ("PENDING", "x")
    with app_conn(user_id=world.office, role="OFFICE_STAFF") as c:
        with pytest.raises(DBAPIError):    # a request can only be filed in your own name
            run(c, "insert into product_change_requests (product_id, request_type, proposed_data, requested_by) values (:p, 'PRODUCT_UPDATE', '{}', :u)", p=pid, u=world.admin)
    with app_conn(user_id=world.salesman, role="SALESMAN") as c:
        with pytest.raises(DBAPIError):
            run(c, "insert into product_change_requests (product_id, request_type, proposed_data, requested_by) values (:p, 'PRODUCT_UPDATE', '{}', :u)", p=pid, u=world.salesman)
    with app_conn(user_id=world.admin, role="ADMIN", commit=True) as c:      # an administrator can decide
        run(c, "update product_change_requests set status = 'APPROVED', reviewed_by = :u, reviewed_at = now() where id = :i", u=world.admin, i=rid)
    assert osql("select status::text from product_change_requests where id = :i", i=rid)[0][0] == "APPROVED"


def test_database_keeps_administrators_unrestricted_on_products(world):
    with app_conn(user_id=world.admin, role="ADMIN") as c:
        run(c, "update products set description = 'by admin', barcode = '999' where id = :p", p=world.product)
        assert run(c, "select description from products where id = :p", p=world.product)[0][0] == "by admin"


# ---- dashboard: cases and loose pieces ------------------------------------------------------------------------------------------------------------
def godown(client, admin):
    s = client.get("/api/v1/dashboard", headers=admin).json()["stock"]
    return s["godownPieces"], s["godownCases"], s["godownLoosePieces"]


def test_dashboard_splits_every_product_by_its_own_pack_size(client, world):
    admin = H(client, world, "admin")
    p0, c0, l0 = godown(client, admin)
    a = world.new_product(per_case=24, half=12, quarter=6)
    world.stock(a, 125)                       # 24 per case: 5 cases + 5 loose
    p1, c1, l1 = godown(client, admin)
    assert (p1 - p0, c1 - c0, l1 - l0) == (125, 5, 5)
    b = world.new_product(per_case=12, half=6, quarter=3)
    world.stock(b, 29)                        # 12 per case: 2 cases + 5 loose
    p2, c2, l2 = godown(client, admin)
    assert (p2 - p1, c2 - c1, l2 - l1) == (29, 2, 5)                  # added product by product: never one common pack size
    world.new_product(per_case=9)             # nothing on hand: contributes nothing
    assert godown(client, admin) == (p2, c2, l2)


def test_dashboard_cases_and_loose_pieces_rebuild_the_pieces_on_hand_and_follow_inactive_products(client, world):
    admin = H(client, world, "admin")
    pid = world.new_product(per_case=10, half=5, quarter=2)
    world.stock(pid, 47)
    p1, c1, l1 = godown(client, admin)
    # an independent calculation straight from the stock tables
    rows = osql("select b.quantity_pieces, (select o.piece_quantity from product_packaging_options o where o.product_id = p.id and o.unit_code = 'CASE' and o.active) "
                "from products p join stock_balances b on b.product_id = p.id join stock_locations l on l.id = b.stock_location_id where p.status = 'APPROVED' and l.location_type = 'GODOWN'")
    cases = sum(q // n for q, n in rows if n)
    loose = sum(q % n if n else q for q, n in rows)
    assert (c1, l1) == (cases, loose) and p1 == sum(q for q, _ in rows)
    assert p1 == sum((q // n) * n + q % n if n else q for q, n in rows)    # whole cases x their own pack size + loose = pieces on hand
    client.patch(f"/api/v1/products/{pid}", headers=admin, json={"status": "INACTIVE"})
    p2, c2, l2 = godown(client, admin)
    assert (p1 - p2, c1 - c2, l1 - l2) == (47, 4, 7)                       # inactive products leave the card entirely


def test_dashboard_card_basis_is_unchanged(client, world):
    admin = H(client, world, "admin")
    s = client.get("/api/v1/dashboard", headers=admin).json()["stock"]
    assert {"godownPieces", "godownCases", "godownLoosePieces", "lowStock", "lowStockCount", "byCategory"} <= set(s)
    assert all(("cases" in r) for r in s["lowStock"])                       # the low-stock table already shows cases next to pieces


def test_mixed_pack_split_handles_empty_stock_and_missing_or_zero_pack_sizes():
    from app.services.dashboard import mixed_pack_split
    assert mixed_pack_split([]) == (0, 0)
    assert mixed_pack_split([(125, 24), (29, 12)]) == (7, 10)         # 5 + 2 whole cases, 5 + 5 loose: product by product
    assert mixed_pack_split([(7, None), (5, 0), (0, 9)]) == (0, 12)    # no usable pack size: loose, nothing divided by zero
    assert mixed_pack_split([(-3, 9)]) == (0, 0)


def test_a_zero_or_missing_pack_size_is_refused(client, world):
    admin = H(client, world, "admin")
    pid = str(world.product)
    assert client.put(f"/api/v1/products/{pid}/packaging", headers=admin, json={"piecesPerCase": 0}).status_code == 422
    assert client.put(f"/api/v1/products/{pid}/packaging", headers=admin, json={}).status_code == 422
    with pytest.raises(DBAPIError, match="full-case option is required"):     # and the database will not keep an approved product without a case size
        osql("update product_packaging_options set active = false where product_id = :p and unit_code = 'CASE'", p=world.product)


# ---- audit follow-up (0037): every column and every write path is classified ---------------------------------------------------------------------
# Where each products column stands. A new column fails test_every_products_column_is_classified until someone decides which side it is on.
COLUMN_RULES = {
    "name": "office now", "hsn_code": "office now", "image_file_id": "office now",
    "description": "approval", "barcode": "approval", "brand_id": "approval", "category_id": "approval (follows the brand)", "manufacturer_id": "approval (follows the brand)",
    "tax_rate": "approval (administrator only: no edit path exists)", "status": "administrator only", "product_code": "fixed after creation",
    "low_stock_pieces": "inventory control (inventory:write), not catalogue data",
    "id": "system", "created_by": "system", "updated_by": "system", "approved_by": "system", "approved_at": "system", "rejection_reason": "system",
    "created_at": "system", "updated_at": "system",
}


def test_every_products_column_is_classified():
    cols = {r[0] for r in osql("select column_name from information_schema.columns where table_schema = 'public' and table_name = 'products'")}
    assert cols == set(COLUMN_RULES), f"unclassified: {cols - set(COLUMN_RULES)}, stale: {set(COLUMN_RULES) - cols}"
    assert {k for k, v in COLUMN_RULES.items() if v.startswith("office now")} == P.STAFF_IMMEDIATE
    assert {k for k, v in COLUMN_RULES.items() if v.startswith("approval") and k in P.FIELDS} == P.STAFF_NEEDS_APPROVAL


def test_office_staff_can_still_set_the_low_stock_level(client, world):
    off = H(client, world, "office")
    assert client.put(f"/api/v1/inventory/products/{world.product}/low-stock", headers=off, json={"pieces": 45}).status_code == 204
    assert osql("select low_stock_pieces from products where id = :p", p=world.product)[0][0] == 45
    assert client.put(f"/api/v1/inventory/products/{world.product}/low-stock", headers=H(client, world, "salesman"), json={"pieces": 1}).status_code == 403


def test_database_refuses_office_packaging_writes_on_an_approved_product(world):
    pid = world.product
    with app_conn(user_id=world.office, role="OFFICE_STAFF") as c:
        for sql in ("update product_packaging_options set piece_quantity = piece_quantity + 1 where product_id = :p and unit_code = 'CASE'",
                    "update product_packaging_options set active = false where product_id = :p",
                    "delete from product_packaging_options where product_id = :p"):
            with pytest.raises(DBAPIError, match="packaging of an approved product"):
                run(c, sql, p=pid)
            c.rollback()
            run(c, "select set_config('app.user_id', :u, true), set_config('app.role', 'OFFICE_STAFF', true)", u=str(world.office))
    assert osql("select piece_quantity from product_packaging_options where product_id = :p and unit_code = 'CASE' and active", p=pid)[0][0] == 9


def test_office_staff_can_still_complete_packaging_of_their_own_pending_product(client, world):
    off = H(client, world, "office")
    pid = world.new_product(approved=False)
    r = client.put(f"/api/v1/products/{pid}/packaging", headers=off, json={"piecesPerCase": 12, "halfCasePieces": 6, "quarterCasePieces": 3})
    assert r.status_code == 200, r.text


def test_administrator_packaging_change_still_works_in_the_database(client, world):
    adm = H(client, world, "admin")
    assert client.put(f"/api/v1/products/{world.product}/packaging", headers=adm, json={"piecesPerCase": 9, "halfCasePieces": None, "quarterCasePieces": None}).status_code == 200


# ---- every stock display agrees (dashboard, office tile, Godown Stock, categories, Stock Reports) --------------------------------------------------
def test_all_stock_views_agree_with_the_stock_tables(client, world):
    adm, off = H(client, world, "admin"), H(client, world, "office")
    for per_case, held in ((24, 125), (12, 29), (9, 40), (6, 0)):
        pid = world.new_product(per_case=per_case, half=per_case // 2, quarter=per_case // 3)
        if held:
            world.stock(pid, held)
    # the oracle: the stock tables themselves, split product by product. The dashboard and Stock Reports count every GODOWN location; the Godown Stock page and the
    # office tile count active godowns only. Production has one active godown, so they are equal there (checked against production separately); the test database
    # keeps inactive godowns from other tests, so each basis gets its own oracle.
    def oracle(active_only):
        rows = osql("select p.id, sum(b.quantity_pieces), (select o.piece_quantity from product_packaging_options o where o.product_id = p.id and o.unit_code = 'CASE' and o.active) "
                    "from products p join stock_balances b on b.product_id = p.id join stock_locations l on l.id = b.stock_location_id where p.status = 'APPROVED' and l.location_type = 'GODOWN'"
                    + (" and l.active" if active_only else "") + " group by p.id")
        return rows, sum(int(q) for _, q, _ in rows), sum(int(q) // n for _, q, n in rows if n), sum(int(q) % n if n else int(q) for _, q, n in rows)
    rows, pieces, cases, loose = oracle(False)
    dash = client.get("/api/v1/dashboard", headers=adm).json()["stock"]
    assert (dash["godownPieces"], dash["godownCases"], dash["godownLoosePieces"]) == (pieces, cases, loose)
    rep = client.get("/api/v1/inventory/reports/products", headers=adm).json()
    assert sum(r["godownPieces"] for r in rep) == pieces                      # Stock Reports use the same godown stock
    _, apieces, acases, aloose = oracle(True)
    for who in (adm, off):                                                   # the office tile reads the Godown Stock summary
        s = client.get("/api/v1/inventory/stock?limit=1", headers=who).json()["summary"]
        assert (s["totalPieces"], s["totalCases"], s["totalLoosePieces"]) == (apieces, acases, aloose)
    full = client.get("/api/v1/inventory/stock?limit=500", headers=adm).json()
    assert sum(c["totalPieces"] for c in full["categories"]) == apieces       # Stock by Category adds back up to the same total
    if full["total"] <= 500:
        assert sum(r["totalPieces"] for r in full["items"]) == apieces        # Godown Stock rows too (nothing counted twice)
    if apieces == pieces:                                                    # one active godown, as in production: every view shows one and the same figure
        assert (s["totalPieces"], s["totalCases"], s["totalLoosePieces"]) == (dash["godownPieces"], dash["godownCases"], dash["godownLoosePieces"])
    low = {x["productId"]: x for x in dash["lowStock"]}
    for pid, q, n in rows:                                                    # the low-stock table shows the same case count per product
        if str(pid) in low:
            assert low[str(pid)]["pieces"] == int(q) and low[str(pid)]["cases"] == int(q) // n
