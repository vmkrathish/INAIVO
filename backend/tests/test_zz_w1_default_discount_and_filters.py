"""Admin-only configuration of a customer's default discount (new orders only; history is untouched) and the extended Orders listing filters."""
import uuid
from datetime import date, timedelta
from decimal import Decimal

from tests.conftest import osql
from tests.test_zz_p1_order_preparation_api import get, post, put  # noqa: F401
from tests.test_zz_p1_order_preparation_db import confirmed_order, flow_on, prepare, rev, submitted_order  # noqa: F401  (flow_on is a fixture)


def cfg(client, world, who, cust, body):
    return put(client, world, who, f"/customers/{cust}/default-discount", body)


def snap(oid):
    return osql("select default_discount_type, default_discount_value from orders where id = :o", o=oid)[0]


def test_only_an_administrator_can_configure_a_default_discount(client, world, flow_on):
    for who in ("office", "salesman", "cust_user1", "cust_user2"):
        r = cfg(client, world, who, world.cust1, {"type": "PERCENT", "value": "5"})
        assert r.status_code == 403, (who, r.text)
    assert osql("select discount_type from customers where id = :c", c=world.cust1)[0][0] is None
    r = client.put(f"/api/v1/customers/{world.cust1}/default-discount", json={"type": "PERCENT", "value": "5"})
    assert r.status_code in (401, 403)                                                         # no token at all
    assert osql("select count(*) from audit_logs where action = 'customer.default_discount_changed'")[0][0] == 0


def test_admin_configures_validates_audits_and_clears_the_default(client, world, flow_on):
    r = cfg(client, world, "admin", world.cust1, {"type": "PERCENT", "value": "7.5"})
    assert r.status_code == 200, r.text
    assert (r.json()["defaultDiscountType"], Decimal(r.json()["defaultDiscountValue"])) == ("PERCENT", Decimal("7.50"))
    for bad in ({"type": "PERCENT", "value": "0"}, {"type": "PERCENT", "value": "100.01"}, {"type": "FIXED", "value": "0"}, {"type": "FIXED", "value": "-1"}, {"type": "COUPON", "value": "5"}):
        assert cfg(client, world, "admin", world.cust1, bad).status_code in (400, 422), bad
    assert osql("select discount_type, discount_value from customers where id = :c", c=world.cust1)[0] == ("PERCENT", Decimal("7.50"))
    assert cfg(client, world, "admin", str(uuid.uuid4()), {"type": "FIXED", "value": "5"}).status_code == 404
    assert osql("select count(*) from audit_logs where action = 'customer.default_discount_changed' and entity_id = :c", c=world.cust1)[0][0] == 1
    assert cfg(client, world, "admin", world.cust1, {"type": "NONE"}).status_code == 200
    assert osql("select discount_type, discount_value from customers where id = :c", c=world.cust1)[0] == (None, None)


def test_the_default_is_visible_to_staff_only(client, world, flow_on):
    cfg(client, world, "admin", world.cust1, {"type": "FIXED", "value": "15"})
    for who in ("admin", "office"):
        d = get(client, world, who, f"/customers/{world.cust1}").json()
        assert d["defaultDiscountType"] == "FIXED"
    d = get(client, world, "salesman", f"/customers/{world.cust1}")
    if d.status_code == 200:
        assert "defaultDiscountType" not in d.json() and "defaultDiscountValue" not in d.json()      # the discount rule is never sent to a salesman


def test_changing_the_default_affects_only_orders_created_afterwards(client, world, flow_on):
    cfg(client, world, "admin", world.cust1, {"type": "PERCENT", "value": "10"})
    old = confirmed_order(client, world)
    prepare(world, old)
    cfg(client, world, "admin", world.cust1, {"type": "FIXED", "value": "40"})
    new = submitted_order(client, world)
    cfg(client, world, "admin", world.cust1, {"type": "NONE"})
    newest = submitted_order(client, world)
    assert snap(old) == ("PERCENT", Decimal("10.00")) and snap(new) == ("FIXED", Decimal("40.00")) and snap(newest) == (None, None)
    r = post(client, world, "office", f"/orders/{old}/discount/apply-default", {"expectedRev": rev(old)})      # the OLD order still applies ITS 10 percent
    assert r.status_code == 200, r.text
    typ, val, amt, sub = osql("select discount_type, discount_value, discount_amount, prepared_subtotal from orders where id = :o", o=old)[0]
    assert (typ, val) == ("PERCENT", Decimal("10.00")) and amt == sub / 10
    assert osql("select count(*) from orders where id = any(cast(:i as uuid[])) and discount_type is not null", i=[new, newest])[0][0] == 0      # nothing applied retroactively


def ids(r):
    assert r.status_code == 200, r.text
    return {i["id"] for i in r.json()["items"]}


def test_the_orders_listing_filters(client, world, flow_on):
    a = confirmed_order(client, world)
    b = submitted_order(client, world)
    num = osql("select order_number from orders where id = :o", o=a)[0][0]
    assert ids(get(client, world, "office", "/orders", orderNumber=num)) == {a}
    assert ids(get(client, world, "office", "/orders", customerCode=osql("select customer_code from customers where id = :c", c=world.cust1)[0][0])) >= {a, b}
    assert ids(get(client, world, "office", "/orders", shop="Test Shop One")) >= {a, b}
    assert ids(get(client, world, "office", "/orders", shop="no such shop")) == set()          # a name nobody has: empty whatever else exists
    assert a in ids(get(client, world, "office", "/orders", status="CONFIRMED")) and b not in ids(get(client, world, "office", "/orders", status="CONFIRMED"))
    today = date.today()
    assert {a, b} <= ids(get(client, world, "office", "/orders", dateFrom=str(today - timedelta(days=1)), dateTo=str(today + timedelta(days=1))))
    assert not ({a, b} & ids(get(client, world, "office", "/orders", dateTo=str(today - timedelta(days=400)))))
    assert {a, b} <= ids(get(client, world, "office", "/orders", origin="CUSTOMER"))
    assert not ({a, b} & ids(get(client, world, "office", "/orders", origin="SALESMAN")))
    cu = osql("select created_by from orders where id = :o", o=a)[0][0]
    assert {a, b} <= ids(get(client, world, "office", "/orders", createdBy=str(cu)))
    assert {a, b} <= ids(get(client, world, "office", "/orders", deliveryStatus="NOT_DISPATCHED"))
    assert not ({a, b} & ids(get(client, world, "office", "/orders", deliveryStatus="DELIVERED")))
    assert {a, b} <= ids(get(client, world, "office", "/orders", invoiceStatus="NONE"))
    assert not ({a, b} & ids(get(client, world, "office", "/orders", invoiceStatus="ISSUED")))
    assert a in ids(get(client, world, "office", "/orders", preparationStatus="NOT_STARTED"))
    assert {a, b} <= ids(get(client, world, "office", "/orders", discountStatus="NONE"))
    route = osql("select route_id from customers where id = :c", c=world.cust1)[0][0]
    if route:
        assert {a, b} <= ids(get(client, world, "office", "/orders", routeId=str(route)))
    assert get(client, world, "office", "/orders", deliveryStatus="BOGUS").status_code == 422


def test_discount_status_filter_follows_the_request_lifecycle(client, world, flow_on):
    oid = confirmed_order(client, world)
    prepare(world, oid)
    assert oid in ids(get(client, world, "office", "/orders", discountStatus="NONE"))
    rid = post(client, world, "office", f"/orders/{oid}/discount/request", {"expectedRev": rev(oid), "type": "PERCENT", "value": "5"}).json()["discountRequestId"]
    assert oid in ids(get(client, world, "office", "/orders", discountStatus="PENDING_ADMIN_APPROVAL"))
    assert oid not in ids(get(client, world, "office", "/orders", discountStatus="NONE"))
    post(client, world, "admin", f"/orders/discount-requests/{rid}/decide", {"approve": True})
    assert oid in ids(get(client, world, "office", "/orders", discountStatus="APPROVED"))
    assert oid not in ids(get(client, world, "office", "/orders", discountStatus="PENDING_ADMIN_APPROVAL"))


def test_customers_still_see_only_their_own_orders_through_the_filters(client, world, flow_on):
    mine = submitted_order(client, world)
    other = submitted_order(client, world, who="cust_user2")
    got = ids(get(client, world, "cust_user1", "/orders", shop="Test Shop"))
    assert mine in got and other not in got


# ---- review fixes: Asia/Kolkata day boundaries, staff-only filters, combined filters, pagination ---------------------------------------------------------------

def test_date_filters_use_whole_asia_kolkata_days(client, world, flow_on):
    late, early, mid = (submitted_order(client, world) for _ in range(3))
    # 2031-03-10 23:59:59 IST  = 2031-03-10 18:29:59 UTC (still the 10th);  2031-03-11 00:00:00 IST = 18:30:00 UTC (the 11th);  midday on the 11th
    osql("update orders set order_date = timestamptz '2031-03-10 18:29:59+00' where id = :o", o=late)
    osql("update orders set order_date = timestamptz '2031-03-10 18:30:00+00' where id = :o", o=early)
    osql("update orders set order_date = timestamptz '2031-03-11 06:00:00+00' where id = :o", o=mid)
    day = lambda a, b: ids(get(client, world, "office", "/orders", dateFrom=a, dateTo=b))
    assert day("2031-03-10", "2031-03-10") == {late}
    assert day("2031-03-11", "2031-03-11") == {early, mid}
    assert day("2031-03-10", "2031-03-11") == {late, early, mid}
    assert day("2031-03-12", "2031-03-12") == set()
    assert ids(get(client, world, "office", "/orders", dateFrom="2031-03-11")) >= {early, mid} and late not in ids(get(client, world, "office", "/orders", dateFrom="2031-03-11"))
    assert get(client, world, "office", "/orders", dateFrom="2031-03-12", dateTo="2031-03-10").status_code == 400


def test_internal_filters_are_refused_to_customers_and_salesmen(client, world, flow_on):
    for who in ("cust_user1", "salesman"):
        for q in ({"discountStatus": "NONE"}, {"createdBy": str(uuid.uuid4())}, {"origin": "CUSTOMER"}, {"preparationStatus": "PREPARED"}):
            r = get(client, world, who, "/orders", **q)
            assert r.status_code == 403, (who, q, r.text)


def test_combined_filters_narrow_and_never_widen(client, world, flow_on):
    a = confirmed_order(client, world)
    b = submitted_order(client, world)
    c2 = submitted_order(client, world, who="cust_user2")
    both = ids(get(client, world, "office", "/orders", status="CONFIRMED", shop="Test Shop One", origin="CUSTOMER", invoiceStatus="NONE", deliveryStatus="NOT_DISPATCHED"))
    assert a in both and b not in both and c2 not in both
    assert not ({a, b, c2} & ids(get(client, world, "office", "/orders", status="CONFIRMED", shop="Test Shop Two")))
    assert not ({a, b, c2} & ids(get(client, world, "office", "/orders", status="DELIVERED", invoiceStatus="NONE")))
    total = lambda **q: get(client, world, "office", "/orders", limit=1, **q).json()["total"]           # totals, so the default page size cannot hide rows
    assert total(status="CONFIRMED", shop="Test Shop One", origin="CUSTOMER", invoiceStatus="NONE", deliveryStatus="NOT_DISPATCHED") <= total(status="CONFIRMED", shop="Test Shop One") <= total(shop="Test Shop One")
    assert total(status="CONFIRMED", shop="Test Shop One") < total(shop="Test Shop One")                  # the status filter really narrowed it (b is SUBMITTED)


def test_pagination_is_stable_and_the_total_ignores_the_page(client, world, flow_on):
    made = {submitted_order(client, world) for _ in range(5)}
    seen, total = [], None
    for off in (0, 2, 4):
        r = get(client, world, "office", "/orders", limit=2, offset=off, shop="Test Shop One")
        assert r.status_code == 200
        total = r.json()["total"]
        seen += [i["id"] for i in r.json()["items"]]
    assert len(seen) == len(set(seen))                                                 # no repeats across pages
    assert total >= 5 and (total > 6 or made <= set(seen))                              # every order appears on some page
    assert total >= 5 and get(client, world, "office", "/orders", limit=2, offset=0, shop="Test Shop One").json()["total"] == total
    assert get(client, world, "office", "/orders", limit=201).status_code == 422
