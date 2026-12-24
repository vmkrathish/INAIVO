"""Phase B1 (backend): ONE order-creation path for Customer, Salesman, Office Staff and Admin. Every order is a CUSTOMER_ORDER in SUBMITTED state; nothing is deducted or reserved at creation;
a salesman holds only the narrow permission to create orders for eligible customers and see his own; Direct Route Sales sit behind the separate, default-off `sale:direct`; cancellation
is a staff action (or the customer's own, while SUBMITTED). Test database only; the feature flag is switched on by `flow_on`."""
import uuid

import pytest

from tests.conftest import osql
from tests.test_zz_p1_order_preparation_api import get, line, post
from tests.test_zz_p1_order_preparation_db import API, H, flow_on, submitted_order  # noqa: F401  (flow_on is a fixture)


@pytest.fixture
def direct_sales_off(monkeypatch):
    from app.core.config import get_settings
    monkeypatch.setattr(get_settings(), "direct_route_sales_enabled", False)


def body(world, customer=None, cases=2, **extra):
    return {**({"customerId": str(customer)} if customer else {}), "items": [line(world.product, "CASE", cases)], **extra}


def stock_state(world):
    """Everything that would change if an order moved or reserved stock: movements, balances and reservations."""
    return (tuple(osql("select count(*), coalesce(sum(quantity_delta_pieces), 0) from stock_movements")[0]), osql("select coalesce(sum(quantity_pieces), 0) from stock_balances")[0][0],
            osql("select count(*) from stock_reservations")[0][0])


def create(client, world, who, customer=None, key=None, **kw):
    return post(client, world, who, "/orders", body(world, customer, **kw), key=key or uuid.uuid4().hex)


def test_every_role_creates_the_same_kind_of_order_through_the_one_endpoint(client, world, flow_on):
    world.stock(world.product, 500)
    made = {}
    for who, customer in (("cust_user1", None), ("salesman", world.cust1), ("office", world.cust1), ("admin", world.cust1)):
        r = create(client, world, who, customer)
        assert r.status_code == 201, (who, r.text)
        made[who] = r.json()["id"]
    for who, oid in made.items():
        row = osql("select order_type, status, customer_id, created_by, grand_total from orders where id = :o", o=oid)[0]
        assert row[0] == "CUSTOMER_ORDER" and row[1] == "SUBMITTED" and str(row[2]) == str(world.cust1), who
        assert row[4] > 0                                                                         # priced by the server from the approved prices
    assert osql("select origin from orders where id = :o", o=made["salesman"])[0][0] == "SALESMAN"
    assert osql("select origin from orders where id = :o", o=made["cust_user1"])[0][0] == "CUSTOMER"
    assert {osql("select origin from orders where id = :o", o=made[w])[0][0] for w in ("office", "admin")} == {"OFFICE"}


def test_creating_an_order_never_moves_or_reserves_stock_and_never_invoices(client, world, flow_on):
    world.stock(world.product, 500)
    before = stock_state(world)
    inv_before = osql("select count(*) from invoices")[0][0]
    for who, customer in (("cust_user1", None), ("salesman", world.cust1), ("office", world.cust1), ("admin", world.cust1)):
        assert create(client, world, who, customer, cases=3).status_code == 201
    assert stock_state(world) == before
    assert osql("select count(*) from invoices")[0][0] == inv_before


def test_the_customer_is_required_for_staff_and_salesmen_and_forbidden_for_customers(client, world, flow_on):
    world.stock(world.product, 500)
    for who in ("salesman", "office", "admin"):
        r = create(client, world, who)
        assert r.status_code == 400 and r.json()["code"] == "CUSTOMER_REQUIRED", (who, r.text)
    assert create(client, world, "cust_user1", world.cust2).status_code == 403                  # a customer cannot order for anybody, not even themselves by id
    assert create(client, world, "cust_user1", world.cust1).status_code == 403
    assert create(client, world, "salesman", uuid.uuid4()).status_code in (400, 403, 404, 409, 422)  # an unknown customer is refused cleanly
    osql("update customers set status = 'INACTIVE' where id = :c", c=world.cust2)
    try:
        assert create(client, world, "salesman", world.cust2).status_code in (400, 403, 404, 409, 422)
    finally:
        osql("update customers set status = 'ACTIVE' where id = :c", c=world.cust2)


def test_prices_and_ownership_fields_cannot_be_chosen_by_the_client(client, world, flow_on):
    world.stock(world.product, 500)
    honest = create(client, world, "salesman", world.cust1).json()
    forged = {**body(world, world.cust1), "unitPrice": 1, "status": "CONFIRMED", "createdBy": str(world.office), "origin": "CUSTOMER", "discountType": "PERCENT", "discountValue": 90}
    r = post(client, world, "salesman", "/orders", forged, key=uuid.uuid4().hex)
    assert r.status_code in (201, 422), r.text
    if r.status_code == 201:
        row = osql("select status, created_by, origin, grand_total, discount_type from orders where id = :o", o=r.json()["id"])[0]
        assert row[0] == "SUBMITTED" and str(row[1]) == str(world.salesman) and row[2] == "SALESMAN" and row[3] == osql("select grand_total from orders where id = :o", o=honest["id"])[0][0] and row[4] is None


def test_duplicate_submissions_create_one_order_and_a_changed_body_is_a_conflict(client, world, flow_on):
    world.stock(world.product, 500)
    for who, customer in (("cust_user1", None), ("salesman", world.cust1), ("office", world.cust1)):
        key = uuid.uuid4().hex
        first = create(client, world, who, customer, key=key)
        again = create(client, world, who, customer, key=key)
        assert first.status_code == 201 and again.status_code == 200 and again.json()["id"] == first.json()["id"], (who, again.text)
        changed = create(client, world, who, customer, key=key, cases=5)
        assert changed.status_code == 409 and changed.json()["code"] == "IDEMPOTENCY_KEY_REUSED", (who, changed.text)
        assert osql("select count(*) from orders where created_by = (select created_by from orders where id = :o) and client_key = :k", o=first.json()["id"], k=key)[0][0] == 1


def test_a_salesman_sees_every_order_of_the_shops_on_his_route(client, world, flow_on):
    world.stock(world.product, 500)
    mine = create(client, world, "salesman", world.cust1).json()["id"]
    theirs = create(client, world, "office", world.cust1).json()["id"]
    customers = submitted_order(client, world)
    got = {i["id"] for i in get(client, world, "salesman", "/orders").json()["items"]}
    assert {mine, customers, theirs} <= got
    for shown in (mine, customers, theirs):
        assert get(client, world, "salesman", f"/orders/{shown}").status_code == 200
    # his orders show no internal billing or discount-handling information
    detail = get(client, world, "salesman", f"/orders/{mine}").json()
    assert "internalRejectionNote" not in detail and detail.get("discountReason") is None


def test_customers_and_salesmen_stay_strictly_scoped_when_orders_are_made_for_others(client, world, flow_on):
    world.stock(world.product, 500)
    for_one = create(client, world, "salesman", world.cust1).json()["id"]
    assert create(client, world, "salesman", world.cust2).status_code == 403          # cust2 is on no route the salesman works
    for_two = create(client, world, "office", world.cust2).json()["id"]
    c1 = {i["id"] for i in get(client, world, "cust_user1", "/orders").json()["items"]}
    c2 = {i["id"] for i in get(client, world, "cust_user2", "/orders").json()["items"]}
    assert for_one in c1 and for_two not in c1 and for_two in c2 and for_one not in c2
    assert get(client, world, "cust_user1", f"/orders/{for_two}").status_code == 404


def test_direct_sales_are_off_by_default_for_everyone_including_the_salesman(client, world, flow_on, direct_sales_off):
    from app.security.permissions import ROLE_PERMISSIONS, permissions_for
    assert not any("sale:direct" in permissions_for(r) for r in ROLE_PERMISSIONS)
    assert "sale:direct" not in ROLE_PERMISSIONS["SALESMAN"] and "sale:create" not in ROLE_PERMISSIONS["SALESMAN"]
    world.stock(world.product, 500)
    field_sales_before = osql("select count(*) from orders where order_type = 'FIELD_SALE'")[0][0]
    sale = {"customerId": str(world.cust1), "items": [line(world.product, "CASE", 1)]}
    for who in ("salesman", "admin", "office", "cust_user1"):
        assert post(client, world, who, "/sales", sale, key=uuid.uuid4().hex).status_code == 403, who
        # viewing is not selling: the salesman keeps the two reads his dashboard and location request use; nobody else gets them
        assert get(client, world, who, "/sales/dashboard").status_code == (200 if who == "salesman" else 403), who
        assert get(client, world, who, "/sales/customers").status_code == (200 if who == "salesman" else 403), who
    assert "sale:direct" not in get(client, world, "salesman", "/auth/me").json().get("permissions", [])
    assert osql("select count(*) from orders where order_type = 'FIELD_SALE'")[0][0] == field_sales_before          # nothing was posted


def test_direct_sales_still_work_exactly_as_before_when_the_owner_switches_them_on(client, world, flow_on):
    world.stock(world.product, 500)
    assert "sale:direct" in get(client, world, "salesman", "/auth/me").json()["permissions"]
    for who in ("admin", "office", "cust_user1"):
        assert post(client, world, who, "/sales", {"customerId": str(world.cust1), "items": [line(world.product, "CASE", 1)]}, key=uuid.uuid4().hex).status_code == 403, who
    assert get(client, world, "salesman", "/sales").status_code == 200                       # history stays readable (sale:read)


def test_historical_direct_sales_stay_readable_to_the_salesman_even_with_the_switch_off(client, world, flow_on, direct_sales_off):
    assert get(client, world, "salesman", "/sales").status_code == 200
    assert get(client, world, "office", "/sales").status_code == 200


def test_a_salesman_cannot_cancel_any_order_not_even_his_own(client, world, flow_on):
    world.stock(world.product, 500)
    mine = create(client, world, "salesman", world.cust1).json()["id"]
    other = create(client, world, "office", world.cust1).json()["id"]
    for oid in (mine, other, uuid.uuid4()):
        r = post(client, world, "salesman", f"/orders/{oid}/cancel", {"reason": "no"})
        assert r.status_code == 403, (oid, r.text)
    assert {osql("select status from orders where id = :o", o=o)[0][0] for o in (mine, other)} == {"SUBMITTED"}


def test_cancellation_rules_for_staff_and_customers(client, world, flow_on):
    world.stock(world.product, 500)
    a = create(client, world, "salesman", world.cust1).json()["id"]
    assert post(client, world, "office", f"/orders/{a}/cancel", {}).status_code in (400, 422)           # a reason is required
    assert post(client, world, "office", f"/orders/{a}/cancel", {"reason": "customer changed mind"}).status_code == 200
    assert osql("select status from orders where id = :o", o=a)[0][0] == "CANCELLED"
    mine = submitted_order(client, world)
    theirs = submitted_order(client, world, who="cust_user2")
    assert post(client, world, "cust_user1", f"/orders/{theirs}/cancel", {}).status_code in (403, 404)    # not their order
    assert post(client, world, "cust_user1", f"/orders/{mine}/cancel", {}).status_code == 200            # their own, while SUBMITTED
    assert osql("select status from orders where id = :o", o=theirs)[0][0] == "SUBMITTED"


def test_discount_rules_are_unchanged_for_orders_created_by_a_salesman(client, world, flow_on):
    world.stock(world.product, 500)
    oid = create(client, world, "salesman", world.cust1).json()["id"]
    for path in (f"/orders/{oid}/discount", f"/orders/{oid}/discount/request", f"/orders/{oid}/discount/apply-default", f"/orders/{oid}/generate-invoice", f"/orders/{oid}/confirm"):
        assert post(client, world, "salesman", path, {"expectedRev": 0, "type": "PERCENT", "value": "5"}).status_code in (403, 405), path
    assert osql("select discount_type, discount_amount from orders where id = :o", o=oid)[0] == (None, None)


def test_the_for_customer_endpoint_still_behaves_as_before(client, world, flow_on):
    world.stock(world.product, 500)
    r = post(client, world, "salesman", "/orders/for-customer", {"customerId": str(world.cust1), "items": [line(world.product, "CASE", 1)]}, key=uuid.uuid4().hex)
    assert r.status_code == 201 and osql("select status, order_type from orders where id = :o", o=r.json()["id"])[0] == ("SUBMITTED", "CUSTOMER_ORDER")


def test_creating_for_a_customer_is_off_while_the_flow_flag_is_off(client, world):
    world.stock(world.product, 500)
    r = create(client, world, "salesman", world.cust1)
    assert r.status_code == 409 and r.json()["code"] == "FEATURE_OFF", r.text
    assert create(client, world, "cust_user1").status_code == 201                                    # the customer's own ordering is unaffected by the flag
