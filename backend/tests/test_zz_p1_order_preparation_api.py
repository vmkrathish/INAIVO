"""P1 through the HTTP API: who may do what, what each role sees (R8), the order-linked draft lock (R5), idempotency, and the regressions that must not move.
Test database only; the feature flag is switched on by `flow_on`, which always switches it off again."""
import uuid
from decimal import Decimal

from tests.conftest import osql
from tests.test_zz_p1_order_preparation_db import (API, PROFILE, H, call, confirmed_order, flow_on, items, rev, state, submitted_order, unit)  # noqa: F401  (flow_on is a fixture)


def post(client, world, who, path, body=None, key=None):
    h = H(client, world, who)
    if key:
        h = {**h, "Idempotency-Key": key}
    return client.post(f"{API}{path}", headers=h, json=body if body is not None else {})


def put(client, world, who, path, body):
    return client.put(f"{API}{path}", headers=H(client, world, who), json=body)


def get(client, world, who, path, **params):
    return client.get(f"{API}{path}", headers=H(client, world, who), params=params)


def line(product, code="CASE", qty=1):
    return {"productId": str(product), "packagingOptionId": unit(product, code), "quantity": qty}


def prepared(client, world, oid, per_item=None, discount=None):
    """start -> set -> confirm [-> discount (confirmed)]; returns the order JSON."""
    r = post(client, world, "office", f"/orders/{oid}/preparation/start")
    assert r.status_code == 200, r.text
    if per_item:
        rows = items(oid)
        body = {"expectedRev": rev(oid), "lines": [{"orderItemId": str(rows[i][0]), "preparedPieces": n} for i, n in per_item.items()]}
        r = put(client, world, "office", f"/orders/{oid}/preparation", body)
        assert r.status_code == 200, r.text
    r = post(client, world, "office", f"/orders/{oid}/preparation/confirm", {"expectedRev": rev(oid)})
    assert r.status_code == 200, r.text
    if discount:
        t, v = discount
        r = put(client, world, "admin", f"/orders/{oid}/discount", {"expectedRev": rev(oid), "type": t, "value": v, "reason": "internal reason", "confirm": True})
        assert r.status_code == 200, r.text
    return r.json()


# ---- the flag ------------------------------------------------------------------------------------------------------------------------------------------------------

def test_the_flag_is_a_registered_setting_that_defaults_to_off(client, world):
    from app.services.settings import REGISTRY
    assert REGISTRY["orders.preparation_flow"]["default"] is False and REGISTRY["orders.preparation_flow"]["kind"] == "bool"
    assert osql("select count(*) from app_settings where setting_key = 'orders.preparation_flow'")[0][0] == 0   # not enabled anywhere


def test_while_the_flag_is_off_every_new_endpoint_is_closed_and_the_old_flow_is_untouched(client, world):
    oid = confirmed_order(client, world, cases=2)
    for who, path, body in (("office", "/orders/customer-picker", None), ("office", f"/orders/{oid}/preparation/start", {}), ("office", f"/orders/{oid}/reject", {"reason": "nope"}),
                            ("office", f"/orders/{oid}/generate-invoice", {"expectedRev": 0})):
        r = client.get(f"{API}{path}", headers=H(client, world, who)) if body is None else post(client, world, who, path, body)
        assert r.status_code == 409 and r.json()["code"] == "FEATURE_OFF", (path, r.text)
    r = post(client, world, "salesman", "/orders/for-customer", {"customerId": str(world.cust2), "items": [line(world.product)]}, key=uuid.uuid4().hex)
    assert r.status_code == 409 and r.json()["code"] == "FEATURE_OFF"
    assert client.put(f"{API}/agency/profile", headers=H(client, world, "admin"), json=PROFILE).status_code == 200
    assert post(client, world, "office", f"/orders/{oid}/invoice").status_code == 200          # the legacy one-click invoice still works
    d = get(client, world, "office", f"/orders/{oid}").json()
    assert d["preparationStatus"] is None and d["discountAmount"] is None


# ---- permissions ----------------------------------------------------------------------------------------------------------------------------------------------

def test_only_staff_and_salesmen_can_place_orders_for_customers_and_only_staff_prepare_discount_or_reject(client, world, flow_on):
    body = {"customerId": str(world.cust1), "items": [line(world.product)]}
    world.stock(world.product, 100)
    assert post(client, world, "cust_user1", "/orders/for-customer", body, key=uuid.uuid4().hex).status_code == 403
    oid = confirmed_order(client, world, cases=2)
    for who in ("salesman", "cust_user1"):
        for path, b in ((f"/orders/{oid}/preparation/start", {}), (f"/orders/{oid}/reject", {"reason": "nope"}), (f"/orders/{oid}/discount/confirm", {"expectedRev": 0}),
                        (f"/orders/{oid}/generate-invoice", {"expectedRev": 0}), (f"/orders/{oid}/sync-invoice", {"expectedRev": 0})):
            assert post(client, world, who, path, b).status_code == 403, (who, path)
        assert put(client, world, who, f"/orders/{oid}/discount", {"expectedRev": 0, "type": "PERCENT", "value": 5}).status_code == 403
    assert client.get(f"{API}/orders/customer-picker", headers=H(client, world, "cust_user1")).status_code == 403


# ---- orders placed for a customer -----------------------------------------------------------------------------------------------------------------------------

def test_the_office_places_an_order_for_a_customer_and_a_retry_returns_the_same_order(client, world, flow_on):
    world.stock(world.product, 100)
    k = uuid.uuid4().hex
    body = {"customerId": str(world.cust1), "items": [line(world.product, qty=2)], "notes": "phoned in"}
    r = post(client, world, "office", "/orders/for-customer", body, key=k)
    assert r.status_code == 201, r.text
    o = r.json()
    assert o["status"] == "SUBMITTED" and o["origin"] == "OFFICE" and o["orderType"] == "CUSTOMER_ORDER" and o["salesmanId"] is None and o["billingRev"] == 0
    again = post(client, world, "office", "/orders/for-customer", body, key=k)
    assert again.status_code == 200 and again.json()["id"] == o["id"] and again.json()["replayed"] is True
    assert osql("select count(*) from orders where client_key = :k", k=k)[0][0] == 1
    osql("update customers set status = 'INACTIVE' where id = :c", c=world.cust2)
    try:
        assert post(client, world, "office", "/orders/for-customer", {**body, "customerId": str(world.cust2)}, key=uuid.uuid4().hex).status_code == 403
    finally:
        osql("update customers set status = 'ACTIVE' where id = :c", c=world.cust2)


def test_a_salesman_places_an_order_for_a_customer_on_his_route_and_sees_no_financial_data(client, world, flow_on):
    world.stock(world.product, 100)
    # other test files create many customers called "Test Shop One": search by a name only this customer has
    old = osql("select shop_name from customers where id = :c", c=world.cust1)[0][0]
    unique = "P1 Picker " + uuid.uuid4().hex[:8]
    osql("update customers set shop_name = :n where id = :c", n=unique, c=world.cust1)
    try:
        pick = get(client, world, "salesman", "/orders/customer-picker", search=unique)
    finally:
        osql("update customers set shop_name = :n where id = :c", n=old, c=world.cust1)
    assert pick.status_code == 200 and [c["id"] for c in pick.json()] == [str(world.cust1)], pick.text
    assert set(pick.json()[0].keys()) == {"id", "customerCode", "shopName", "ownerName", "city", "phone"}
    refused = post(client, world, "salesman", "/orders/for-customer", {"customerId": str(world.cust2), "items": [line(world.product)]}, key=uuid.uuid4().hex)
    assert refused.status_code == 403 and refused.json()["code"] == "CUSTOMER_NOT_ON_YOUR_ROUTE"      # cust2 is on none of his routes
    r = post(client, world, "salesman", "/orders/for-customer", {"customerId": str(world.cust1), "items": [line(world.product)]}, key=uuid.uuid4().hex)
    assert r.status_code == 201, r.text
    o = r.json()
    assert o["origin"] == "SALESMAN" and o["salesmanId"] == str(world.salesman)
    assert get(client, world, "salesman", f"/orders/{o['id']}").status_code == 200
    mine = get(client, world, "salesman", "/orders", search=o["orderNumber"]).json()
    assert [x["id"] for x in mine["items"]] == [o["id"]] and mine["items"][0]["origin"] == "SALESMAN"
    assert get(client, world, "cust_user1", f"/orders/{o['id']}").status_code == 200       # the customer sees an order placed for him
    assert get(client, world, "cust_user2", f"/orders/{o['id']}").status_code == 404       # another customer does not


# ---- the whole flow --------------------------------------------------------------------------------------------------------------------------------------------

def test_prepare_discount_invoice_issue_and_deliver_on_the_prepared_quantity(client, world, flow_on):
    assert client.put(f"{API}/agency/profile", headers=H(client, world, "admin"), json=PROFILE).status_code == 200
    oid = confirmed_order(client, world, cases=3)
    o = prepared(client, world, oid, per_item={0: 18}, discount=("PERCENT", "10"))
    assert o["preparationStatus"] == "PREPARED" and o["preparedSubtotal"] == "600.00" and o["discountAmount"] == "60.00" and o["finalAmount"] == "540.00" and o["discountConfirmed"] is True
    # Phase D: the API no longer creates order-linked drafts (see test_zz_d); an EXISTING draft is made here through the database function, as legacy data would be
    assert post(client, world, "office", f"/orders/{oid}/generate-invoice", {"expectedRev": rev(oid)}, key=uuid.uuid4().hex).status_code == 409
    inv_id = str(call(world, "office", "select order_generate_invoice(:o, :r, :k)", o=oid, r=rev(oid), k=uuid.uuid4().hex)[0][0])
    assert osql("select status from invoices where id = :i", i=inv_id)[0][0] == "DRAFT"
    d = get(client, world, "office", f"/invoices/{inv_id}").json()
    assert Decimal(d["grandTotal"]) == Decimal("540") and Decimal(d["discountTotal"]) == Decimal("60.00")
    # R5: the draft follows its order; quantities and discounts are not edited on the invoice, vehicle and notes still are
    line_edit = {"lines": [{"productId": str(world.product), "cases": 3, "pieces": 0, "lineType": "ORDERED", "orderItemId": str(items(oid)[0][0])}]}
    r = put(client, world, "office", f"/invoices/{inv_id}", line_edit)
    assert r.status_code == 409 and r.json()["code"] == "ORDER_LINKED_DRAFT_LOCKED", r.text
    r = put(client, world, "office", f"/invoices/{inv_id}", {"discount": {"type": "FIXED", "value": "1.00"}})
    assert r.status_code == 409 and r.json()["code"] == "ORDER_LINKED_DRAFT_LOCKED"
    assert put(client, world, "office", f"/invoices/{inv_id}", {"vehicleNumber": "TN01AB1234", "notes": "leave at gate"}).status_code == 200
    r = post(client, world, "office", f"/invoices/{inv_id}/issue")
    assert r.status_code == 200, r.text
    assert get(client, world, "office", f"/orders/{oid}").json()["status"] == "INVOICED"
    f = post(client, world, "office", f"/orders/{oid}/fulfil", {"source": "GODOWN"}, key=uuid.uuid4().hex)       # no lines: "everything still undelivered" = the PREPARED quantity
    assert f.status_code == 200, f.text
    done = f.json()
    assert done["status"] == "DELIVERED" and sum(i["fulfilledPieces"] for i in done["items"]) == 18


def test_a_stale_screen_is_refused_and_bad_discounts_are_clean_errors(client, world, flow_on):
    oid = confirmed_order(client, world, cases=2)
    prepared(client, world, oid)
    stale = rev(oid) - 1
    r = put(client, world, "admin", f"/orders/{oid}/discount", {"expectedRev": stale, "type": "PERCENT", "value": "5"})
    assert r.status_code == 409 and r.json()["code"] == "STALE_REVISION", r.text
    for t, v in (("PERCENT", "100.01"), ("FIXED", "600.01"), ("PERCENT", "2.555"), ("COUPON", "1")):
        r = put(client, world, "admin", f"/orders/{oid}/discount", {"expectedRev": rev(oid), "type": t, "value": v})
        assert r.status_code in (400, 422), (t, v, r.text)
    r = put(client, world, "admin", f"/orders/{oid}/discount", {"expectedRev": rev(oid), "type": "FIXED", "value": "600.00", "confirm": True})
    assert r.status_code == 200 and r.json()["finalAmount"] == "0.00"                           # up to the whole bill is allowed, never more


def test_a_manual_invoice_still_gets_the_customers_standing_discount_but_an_order_linked_one_does_not(client, world):
    world.stock(world.product, 500)
    osql("update customers set discount_type = 'PERCENT', discount_value = 10 where id = :c", c=world.cust1)
    try:
        assert client.put(f"{API}/agency/profile", headers=H(client, world, "admin"), json=PROFILE).status_code == 200
        oid = confirmed_order(client, world, cases=2)
        d = post(client, world, "office", "/invoices", {"orderId": str(oid)}, key=uuid.uuid4().hex)
        assert d.status_code == 201, d.text
        assert Decimal(d.json()["discountTotal"]) == 0                                       # decision 1: the order's preparation is the only source of an order invoice's discount
        m = post(client, world, "office", "/invoices", {"customerId": str(world.cust1), "lines": [{"productId": str(world.product), "cases": 1, "pieces": 0, "lineType": "ORDERED", "ratePerCase": "300.00"}]},
                 key=uuid.uuid4().hex)
        assert m.status_code == 201, m.text
        assert Decimal(m.json()["discountTotal"]) == Decimal("30.00") and m.json()["sourceType"] == "MANUAL"   # MANUAL behaviour is preserved
    finally:
        osql("update customers set discount_type = null, discount_value = null where id = :c", c=world.cust1)


def test_with_the_flow_on_the_old_ways_to_invoice_an_order_say_why(client, world, flow_on):
    oid = confirmed_order(client, world, cases=2)
    r = post(client, world, "office", f"/orders/{oid}/invoice")
    assert r.status_code == 409 and r.json()["code"] == "USE_ORDER_PREPARATION"
    r = post(client, world, "office", "/invoices", {"orderId": str(oid)}, key=uuid.uuid4().hex)
    assert r.status_code == 409, r.text
    assert osql("select count(*) from invoices where order_id = :o", o=oid)[0][0] == 0


# ---- R8: what each role sees -----------------------------------------------------------------------------------------------------------------------------------

def test_each_role_sees_only_its_own_slice_of_the_preparation_and_discount(client, world, flow_on):
    oid = confirmed_order(client, world, cases=3)
    mid = get(client, world, "cust_user1", f"/orders/{oid}").json()
    prepared(client, world, oid, per_item={0: 18})                                           # confirmed quantities, no discount yet
    cust = get(client, world, "cust_user1", f"/orders/{oid}").json()
    assert cust["preparationStatus"] == "PREPARED" and cust["items"][0]["preparedPieces"] == 18 and cust["preparedSubtotal"] == "600.00"
    assert cust["discountAmount"] is None                                                    # no figure until the discount step is confirmed
    put(client, world, "admin", f"/orders/{oid}/discount", {"expectedRev": rev(oid), "type": "PERCENT", "value": "10", "reason": "INTERNAL-REASON-XYZ", "confirm": True})
    staff = get(client, world, "office", f"/orders/{oid}").json()
    assert staff["internal"]["discountReason"] == "INTERNAL-REASON-XYZ" and staff["internal"]["confirmedByName"] and staff["billingRev"] == rev(oid)
    assert staff["items"][0]["reservedPieces"] == 27
    cust = get(client, world, "cust_user1", f"/orders/{oid}").json()
    assert cust["discountType"] == "PERCENT" and cust["discountAmount"] == "60.00" and cust["finalAmount"] == "540.00"
    blob = str(cust)
    for secret in ("INTERNAL-REASON-XYZ", "internal", "billingRev", "reservedPieces", "createdByRole"):
        assert secret not in blob, secret
    assert "internal" not in mid and mid["preparationStatus"] is None
    # the salesman who placed an order sees the same customer-facing slice of it
    world.stock(world.product, 100)
    mine = post(client, world, "salesman", "/orders/for-customer", {"customerId": str(world.cust1), "items": [line(world.product, qty=2)]}, key=uuid.uuid4().hex).json()
    post(client, world, "office", f"/orders/{mine['id']}/confirm", {})
    prepared(client, world, mine["id"], discount=("FIXED", "20"))
    sm = get(client, world, "salesman", f"/orders/{mine['id']}").json()
    assert sm["discountAmount"] == "20.00" and sm["finalAmount"] == "580.00" and "internal" not in sm and "billingRev" not in sm and "reservedPieces" not in str(sm)
    assert client.get(f"{API}/invoices", headers=H(client, world, "salesman")).status_code in (200, 403)


def test_the_rejection_reason_reaches_the_creator_and_the_internal_note_does_not(client, world, flow_on):
    oid = submitted_order(client, world, cases=1)
    r = post(client, world, "office", f"/orders/{oid}/reject", {"reason": "We cannot supply this product", "internalNote": "INTERNAL-NOTE-ABC"})
    assert r.status_code == 200 and r.json()["status"] == "REJECTED"
    c = get(client, world, "cust_user1", f"/orders/{oid}").json()
    assert c["status"] == "REJECTED" and c["rejectionReason"] == "We cannot supply this product" and "INTERNAL-NOTE-ABC" not in str(c)
    assert get(client, world, "office", f"/orders/{oid}").json()["internal"]["internalRejectionNote"] == "INTERNAL-NOTE-ABC"
    assert get(client, world, "office", "/orders", status="REJECTED").status_code == 200
    assert post(client, world, "office", f"/orders/{oid}/confirm", {}).status_code == 409           # a rejected order cannot be accepted
    assert post(client, world, "office", f"/orders/{oid}/reject", {"reason": "x"}).status_code == 422   # a reason is mandatory
    assert post(client, world, "cust_user1", f"/orders/{oid}/cancel", {}).status_code == 409         # rejected is not cancellable


# ---- idempotency -----------------------------------------------------------------------------------------------------------------------------------------------

def test_repeating_each_step_is_safe(client, world, flow_on):
    oid = confirmed_order(client, world, cases=2)
    a = post(client, world, "office", f"/orders/{oid}/preparation/start").json()
    b = post(client, world, "office", f"/orders/{oid}/preparation/start").json()
    assert a["billingRev"] == b["billingRev"] == 1
    rows = items(oid)
    body = {"expectedRev": rev(oid), "lines": [{"orderItemId": str(rows[0][0]), "preparedPieces": 9}]}
    assert put(client, world, "office", f"/orders/{oid}/preparation", body).status_code == 200
    r2 = put(client, world, "office", f"/orders/{oid}/preparation", {**body, "expectedRev": rev(oid)})
    assert r2.status_code == 200 and rev(oid) == 2                                           # the same quantities again: no new revision
    post(client, world, "office", f"/orders/{oid}/preparation/confirm", {"expectedRev": rev(oid)})
    put(client, world, "office", f"/orders/{oid}/discount", {"expectedRev": rev(oid), "type": "NONE", "value": "0", "confirm": True})
    k = uuid.uuid4().hex
    g1 = call(world, "office", "select order_generate_invoice(:o, :r, :k)", o=oid, r=rev(oid), k=k)[0][0]
    g2 = call(world, "office", "select order_generate_invoice(:o, :r, :k)", o=oid, r=rev(oid), k=k)[0][0]
    assert g1 == g2
    assert osql("select count(*) from invoices where order_id = :o", o=oid)[0][0] == 1


def test_the_rejection_reason_in_the_api_goes_to_the_creator_and_staff_only(client, world, flow_on):
    world.stock(world.product, 500)
    r = post(client, world, "salesman", "/orders/for-customer", {"customerId": str(world.cust1), "items": [line(world.product)]}, key=uuid.uuid4().hex)
    assert r.status_code == 201, r.text
    oid = r.json()["id"]
    assert post(client, world, "office", f"/orders/{oid}/reject", {"reason": "Only for the creator", "internalNote": "NOTE-XYZ"}).status_code == 200
    assert get(client, world, "salesman", f"/orders/{oid}").json()["rejectionReason"] == "Only for the creator"      # the creator
    assert get(client, world, "office", f"/orders/{oid}").json()["rejectionReason"] == "Only for the creator"        # staff
    other = get(client, world, "cust_user1", f"/orders/{oid}")                                                       # a user who can read the order but did not place it
    assert other.status_code == 200 and other.json()["status"] == "REJECTED"
    assert other.json()["rejectionReason"] is None and "Only for the creator" not in other.text and "NOTE-XYZ" not in other.text
    lst = get(client, world, "cust_user1", "/orders", status="REJECTED")
    assert lst.status_code == 200 and "Only for the creator" not in lst.text


def test_the_customer_search_endpoint_searches_shop_owner_and_phone_and_caps_the_result(client, world, flow_on):
    name, owner, phone = osql("select shop_name, owner_name, phone from customers where id = :c", c=world.cust2)[0]
    unique = "P1Search" + uuid.uuid4().hex[:6]
    osql("update customers set shop_name = :n, owner_name = :o, phone = :p where id = :c", n=unique + " Stores", o=unique + " Owner", p="9" + uuid.uuid4().int.__str__()[:9], c=world.cust2)
    new_phone = osql("select phone from customers where id = :c", c=world.cust2)[0][0]
    try:
        for who in ("office", "salesman"):
            for term in (unique + " Stores", unique + " Owner", new_phone):
                rows = get(client, world, who, "/orders/customer-picker", search=term).json()
                assert [r["id"] for r in rows] == ([str(world.cust2)] if who == "office" else []), (who, term)      # cust2 is on no route: staff find it, the salesman does not
        assert get(client, world, "office", "/orders/customer-picker", search=unique, limit=1).status_code == 200
        assert len(get(client, world, "office", "/orders/customer-picker", limit=1).json()) == 1
        assert len(get(client, world, "office", "/orders/customer-picker").json()) <= 25                     # default cap
        assert get(client, world, "office", "/orders/customer-picker", limit=51).status_code == 422          # hard cap 50
        assert get(client, world, "office", "/orders/customer-picker", limit=0).status_code == 422
        assert get(client, world, "office", "/orders/customer-picker", search="x" * 101).status_code == 422
    finally:
        osql("update customers set shop_name = :n, owner_name = :o, phone = :p where id = :c", n=name, o=owner, p=phone, c=world.cust2)
