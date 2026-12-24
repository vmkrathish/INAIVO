"""A salesman reads (and only reads) every order of the shops on his route, whoever placed it. Test database only; the flag is switched on by `flow_on`."""
import uuid

import pytest
from sqlalchemy.exc import DBAPIError

from tests.conftest import PW_HASH, _phone, osql
from tests.test_zz_p1_order_preparation_api import get, line, post
from tests.test_zz_p1_order_preparation_db import API, H, call, flow_on, refused  # noqa: F401  (flow_on is a fixture)


@pytest.fixture()
def two_routes(client, world):
    """Customer One is on the world's salesman's route; Customer Two is on Route 2, which belongs to Salesman B."""
    world.stock(world.product, 500)
    b = osql("insert into users (full_name, phone, password_hash, role) values ('Salesman B', :p, :h, 'SALESMAN') returning id", p=_phone(), h=PW_HASH)[0][0]
    world.salesman_b, world.users["salesman_b"] = b, osql("select phone from users where id = :i", i=b)[0][0]
    route2 = osql("insert into routes (route_name, route_code) values (:n, :c) returning id", n=f"Route two {world.s}", c=f"R2{world.s}".upper()[:30])[0][0]
    osql("insert into salesman_route_assignments (salesman_id, route_id, effective_from) values (:s, :r, current_date - 30)", s=b, r=route2)
    osql("insert into customer_route_assignments (customer_id, route_id, effective_from) values (:c, :r, current_date - 30)", c=world.cust2, r=route2)
    return route2


def own_order(client, world, who):
    r = post(client, world, who, "/orders", {"items": [line(world.product, qty=2)], "notes": "Ring the bell"}, key=uuid.uuid4().hex)
    assert r.status_code == 201, r.text
    return r.json()["id"]


def for_customer(client, world, who, customer):
    r = post(client, world, who, "/orders", {"customerId": str(customer), "items": [line(world.product)]}, key=uuid.uuid4().hex)
    assert r.status_code == 201, r.text
    return r.json()["id"]


def listed(client, world, who, **params):
    r = get(client, world, who, "/orders", limit=200, **params)
    assert r.status_code == 200, r.text
    ids = [o["id"] for o in r.json()["items"]]
    assert len(ids) == len(set(ids)) == r.json()["total"], "an order is listed twice, or the count disagrees"
    return set(ids)


def seen(client, world, who, oid):
    return get(client, world, who, f"/orders/{oid}").status_code


def keys_of(value):
    if isinstance(value, dict):
        return set(value) | {k for v in value.values() for k in keys_of(v)}
    return {k for v in value for k in keys_of(v)} if isinstance(value, list) else set()


@pytest.mark.usefixtures("route_limits")
def test_each_role_sees_exactly_its_orders(client, world, flow_on, two_routes):
    a, b = own_order(client, world, "cust_user1"), own_order(client, world, "cust_user2")
    mine = for_customer(client, world, "salesman", world.cust1)          # created by him AND on his route: still once
    assert listed(client, world, "salesman") == {a, mine}
    assert listed(client, world, "salesman_b") == {b}
    assert seen(client, world, "salesman", a) == 200 and seen(client, world, "salesman", b) == 404
    assert seen(client, world, "salesman_b", a) == 404 and seen(client, world, "salesman_b", mine) == 404
    for who in ("admin", "office"):
        assert listed(client, world, who, customerId=str(world.cust1)) == {a, mine}      # filtered: the whole database may hold more than one page
        assert listed(client, world, who, customerId=str(world.cust2)) == {b}
    assert listed(client, world, "cust_user1") == {a, mine}
    assert listed(client, world, "cust_user2") == {b} and seen(client, world, "cust_user2", a) == 404
    for params in ({"search": "Test Shop Two"}, {"customerId": str(world.cust2)}, {"routeId": str(two_routes)}):
        assert get(client, world, "salesman", "/orders", **params).json()["items"] == [], params


@pytest.mark.usefixtures("route_limits")
@pytest.mark.parametrize("placed_by", ["cust_user1", "salesman", "office", "admin"])
def test_every_origin_is_visible_on_his_route_and_nowhere_else(client, world, flow_on, two_routes, placed_by):
    oid = own_order(client, world, placed_by) if placed_by == "cust_user1" else for_customer(client, world, placed_by, world.cust1)
    other = own_order(client, world, "cust_user2") if placed_by == "cust_user1" else for_customer(client, world, "salesman_b" if placed_by == "salesman" else placed_by, world.cust2)
    assert seen(client, world, "salesman", oid) == 200 and oid in listed(client, world, "salesman", customerId=str(world.cust1))
    assert seen(client, world, "salesman", other) == 404 and listed(client, world, "salesman", customerId=str(world.cust2)) == set()
    assert seen(client, world, "salesman_b", oid) == 404 and seen(client, world, "salesman_b", other) == 200
    row = next(o for o in get(client, world, "salesman", "/orders").json()["items"] if o["id"] == oid)
    assert row["shopName"] == "Test Shop One" and "customerCode" in row and "routeName" in row


@pytest.mark.usefixtures("route_limits")
def test_only_assignments_in_force_today_count(client, world, flow_on, two_routes):
    oid = for_customer(client, world, "office", world.cust2)
    assert seen(client, world, "salesman", oid) == 404
    osql("update salesman_route_assignments set effective_from = current_date + 1 where salesman_id = :s", s=world.salesman)
    mine_later = for_customer(client, world, "office", world.cust1)
    assert seen(client, world, "salesman", mine_later) == 404          # his assignment starts tomorrow
    osql("update salesman_route_assignments set effective_from = current_date - 30, effective_to = current_date - 1 where salesman_id = :s", s=world.salesman)
    assert seen(client, world, "salesman", mine_later) == 404          # it ended yesterday
    osql("update salesman_route_assignments set effective_to = current_date where salesman_id = :s", s=world.salesman)
    assert seen(client, world, "salesman", mine_later) == 200          # the last day counts
    assert seen(client, world, "salesman", oid) == 404


def test_the_salesman_view_carries_no_internal_or_configuration_fields(client, world, flow_on, two_routes):
    oid = own_order(client, world, "cust_user1")
    assert post(client, world, "admin", f"/orders/{oid}/confirm", {"discount": {"mode": "PERCENT", "value": 10}}).status_code == 200
    osql("update order_billing_internal set staff_note = 'office only: slow payer' where order_id = :o", o=oid)
    r = get(client, world, "salesman", f"/orders/{oid}")
    assert r.status_code == 200 and "slow payer" not in r.text
    hidden = {"internal", "staffNote", "editHistory", "replacedDiscount", "discountType", "discountValue", "discountReason", "creditLimit", "balanceDue", "preparedSubtotal",
              "customerPhone", "invoiceMismatch", "billingRev", "defaultDiscountType", "pendingDiscountRequest"}
    assert not hidden & keys_of(r.json())
    assert r.json().get("editable") in (False, None) and r.json()["reservationEvents"] == []
    row = next(o for o in get(client, world, "salesman", "/orders").json()["items"] if o["id"] == oid)
    assert not {"grandTotal", "finalAmount", "unitPrice"} & {k for k in keys_of(row) if row.get(k) is not None}


def test_reading_gives_no_way_to_change_a_customers_order(client, world, flow_on, two_routes):
    oid = own_order(client, world, "cust_user1")
    before = osql("select status, subtotal, grand_total, billing_rev, (select count(*) from order_items where order_id = o.id) from orders o where id = :o", o=oid)[0]
    item = get(client, world, "salesman", f"/orders/{oid}").json()["items"][0]["id"]
    body = {"items": [{"itemId": item, "quantity": 9}], "expectedRev": before[3]}
    h = H(client, world, "salesman")
    calls = [("post", "confirm", {}), ("post", "reject", {"reason": "no"}), ("post", "cancel", {"reason": "no"}), ("put", "", body), ("post", "edit-preview", body),
             ("put", "discount", {"mode": "PERCENT", "value": 50, "expectedRev": before[3]}), ("post", "discount/request", {"mode": "PERCENT", "value": 50, "expectedRev": before[3], "reason": "x"}),
             ("put", "preparation", {"items": [], "expectedRev": before[3]}), ("post", "preparation/start", {}), ("post", "replace", {"reason": "no"}), ("post", "invoice", {}),
             ("post", "issue-invoice", {}), ("post", "generate-invoice", {}), ("post", "fulfil", {"items": []})]
    for method, tail, payload in calls:
        url = f"{API}/orders/{oid}" + (f"/{tail}" if tail else "")
        r = getattr(client, method)(url, headers={**h, "Idempotency-Key": uuid.uuid4().hex}, json=payload)
        assert r.status_code in (403, 404, 405, 422), (tail, r.status_code, r.text)
    assert client.delete(f"{API}/orders/{oid}", headers=h).status_code in (403, 404, 405)
    after = osql("select status, subtotal, grand_total, billing_rev, (select count(*) from order_items where order_id = o.id) from orders o where id = :o", o=oid)[0]
    assert tuple(after) == tuple(before)


def test_the_database_itself_refuses_the_salesmans_writes(client, world, flow_on, two_routes):
    """Behind the API: with the salesman's own database session, seeing the order gives no insert, update or delete."""
    oid = own_order(client, world, "cust_user1")
    add = ("insert into order_items (order_id, product_id, packaging_option_id, quantity_pieces, unit_price, line_total, product_code_snapshot, product_name_snapshot) "
           "values (:o, :p, :k, 9, 1, 9, 'X', 'X')")
    refused(world, "salesman", add, "42501", o=oid, p=world.product, k=line(world.product)["packagingOptionId"])
    assert call(world, "salesman", "select count(*) from orders where id = :o", o=oid)[0][0] == 1
    for sql in ("update orders set status = 'CANCELLED' where id = :o returning id", "update order_items set quantity_pieces = 1 where order_id = :o returning id",
                "delete from order_items where order_id = :o returning id", "delete from orders where id = :o returning id"):
        try:
            assert not call(world, "salesman", sql, o=oid), sql
        except DBAPIError:
            pass                                                         # refused outright (no grant) is as good as matching no row
    assert osql("select status, (select count(*) from order_items where order_id = o.id) from orders o where id = :o", o=oid)[0] == ("SUBMITTED", 1)


@pytest.mark.usefixtures("route_limits")
def test_moving_the_shop_to_another_route_moves_the_visibility(client, world, flow_on, two_routes):
    a = own_order(client, world, "cust_user1")
    mine = for_customer(client, world, "salesman", world.cust1)
    office = for_customer(client, world, "office", world.cust1)
    unrelated = for_customer(client, world, "office", world.cust2)       # Salesman B's shop throughout: the move must not show it to anyone new
    osql("update customer_route_assignments set effective_to = current_date - 1 where customer_id = :c", c=world.cust1)
    osql("insert into customer_route_assignments (customer_id, route_id, effective_from) values (:c, :r, current_date)", c=world.cust1, r=two_routes)
    assert listed(client, world, "salesman") == {mine}                   # what he created stays his
    assert seen(client, world, "salesman", a) == 404 and seen(client, world, "salesman", office) == 404
    assert {a, office, mine, unrelated} <= listed(client, world, "salesman_b")   # the shop brings its history to its new route
    assert seen(client, world, "salesman", unrelated) == 404


@pytest.mark.usefixtures("route_limits")
def test_a_delivery_assigned_to_him_shows_that_order_and_only_to_him(client, world, flow_on, two_routes):
    b = own_order(client, world, "cust_user2")
    osql("insert into deliveries (delivery_number, order_id, customer_id, assigned_salesman_id) values (:n, :o, :c, :s)", n=f"DLV-T{world.s}", o=b, c=world.cust2, s=world.salesman)
    assert seen(client, world, "salesman", b) == 200 and b in listed(client, world, "salesman")
    osql("update deliveries set assigned_salesman_id = :s where order_id = :o", s=world.salesman_b, o=b)
    assert seen(client, world, "salesman", b) == 404
