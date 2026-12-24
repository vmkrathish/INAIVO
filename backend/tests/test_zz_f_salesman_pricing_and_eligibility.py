"""Two salesman rules, enforced by the server whatever a screen shows. Test database only.

1. Pricing visibility: a salesman sees the server-calculated line totals, subtotal, discount amount and final payable amount, read-only, and never the discount rule, cost, margin, pending
   requests or audit facts.
2. Customer eligibility: a salesman creates an order only for an ACTIVE customer on a route he works today (salesman_route_assignments ALL or SPECIFIC route, customer_route_assignments
   current row, active route: app_salesman_has_customer). Administrators and office staff are not bound by routes. Nothing is created for a refused attempt.
"""
import re
import uuid
from decimal import Decimal

import pytest
from tests.conftest import osql
from tests.test_zz_b1_common_order_path import body, create
from tests.test_zz_b2_order_visibility import COST_LIKE, all_keys, lifecycle_order
from tests.test_zz_b2_quote_and_picker import quote, set_default
from tests.test_zz_p1_order_preparation_api import get, post
from tests.test_zz_p1_order_preparation_db import flow_on  # noqa: F401  (fixture)

CONFIG_KEYS = {"type", "value", "discountType", "discountValue", "defaultDiscountType", "defaultDiscountValue", "discountReason"}
NEVER = {"pieceMrp", "caseMrp", "pendingPrice", "creditLimit", "balanceDue", "taxAmount", "taxRate", "hsnCode", "grandTotal", "preparedSubtotal", "pendingDiscountRequest",
         "lastDiscountDecision", "internal", "billingRev", "createdByRole", "appliedByName", "confirmedByName", "preparedByName", "internalRejectionNote"}


def order_count():
    return osql("select count(*) from orders")[0][0]


def code_of(cid):
    return osql("select customer_code from customers where id = :c", c=cid)[0][0]


def picker_ids(client, world, who, term="Test Shop"):
    r = get(client, world, who, "/orders/customer-picker", search=term)
    assert r.status_code == 200, (who, r.text)
    return {str(i["id"]) for i in (r.json()["items"] if isinstance(r.json(), dict) else r.json())}


# ---- 1. pricing visibility -------------------------------------------------------------------------------------------------------------------------------------

def test_the_salesman_quote_shows_line_totals_subtotal_discount_amount_and_final_amount_read_only(client, world, flow_on):
    world.stock(world.product, 500)
    set_default(world, "PERCENT", 10)
    q = quote(client, world, "salesman", world.cust1, cases=2).json()
    assert Decimal(q["lines"][0]["lineTotal"]) == Decimal("600") and Decimal(q["subtotal"]) == Decimal("600")
    assert Decimal(q["discount"]["amount"]) == Decimal("60") and Decimal(q["finalAmount"]) == Decimal("540")
    assert set(q["discount"]) == {"state", "amount"}                                    # the amount, not the rule
    staff = quote(client, world, "office", world.cust1, cases=2).json()
    assert (q["subtotal"], q["discount"]["amount"], q["finalAmount"], q["lines"][0]["lineTotal"]) == (staff["subtotal"], staff["discount"]["amount"], staff["finalAmount"], staff["lines"][0]["lineTotal"])
    keys = all_keys(q)
    assert not (keys & (NEVER | (CONFIG_KEYS - {"type", "value"}))), sorted(keys & NEVER)
    assert "type" not in q["discount"] and "value" not in q["discount"]
    assert not [k for k in keys if COST_LIKE.search(k)]
    assert staff["discount"]["type"] == "PERCENT"                                        # staff still see the configuration


def test_client_supplied_prices_and_discounts_never_change_what_the_salesman_is_quoted_or_charged(client, world, flow_on):
    world.stock(world.product, 500)
    honest = quote(client, world, "salesman", world.cust1, cases=2).json()
    forged = {**body(world, world.cust1, cases=2), "subtotal": "2.00", "finalAmount": "1.00", "discountAmount": "599", "unitPrice": "0.01"}
    q = post(client, world, "salesman", "/orders/quote", forged)
    assert q.status_code in (200, 422)                                                  # unknown money fields are either refused or ignored, never used
    if q.status_code == 200:
        assert (q.json()["subtotal"], q.json()["finalAmount"], q.json()["discount"]["amount"]) == (honest["subtotal"], honest["finalAmount"], honest["discount"]["amount"])
    r = post(client, world, "salesman", "/orders", forged, key=uuid.uuid4().hex)
    assert r.status_code in (201, 422)
    if r.status_code == 201:
        assert Decimal(osql("select grand_total from orders where id = :o", o=r.json()["id"])[0][0]) == Decimal(honest["subtotal"])
        assert osql("select coalesce(discount_amount, 0) from orders where id = :o", o=r.json()["id"])[0][0] == 0


def test_a_salesman_sees_his_own_order_figures_read_only_and_never_the_rule_cost_requests_or_audit(client, world, flow_on):
    oid = lifecycle_order(client, world)
    d = get(client, world, "salesman", f"/orders/{oid}").json()
    assert Decimal(d["subtotal"]) == Decimal("600") and Decimal(d["discountAmount"]) == Decimal("60") and Decimal(d["finalAmount"]) == Decimal("540")
    assert all(Decimal(i["lineTotal"]) > 0 for i in d["items"])
    keys = all_keys(d)
    assert not (keys & (NEVER | CONFIG_KEYS)), sorted(keys & (NEVER | CONFIG_KEYS))
    assert not [k for k in keys if COST_LIKE.search(k)]
    assert not [k for k in keys if re.search(r"audit|margin", k, re.I)]
    listing = all_keys(get(client, world, "salesman", "/orders").json())
    assert not (listing & {"lineTotal", "subtotal", "finalAmount", "discountAmount", "grandTotal"}), "the history list carries no money"
    # read-only: he cannot change a figure, apply or request a discount, or confirm anything
    for method, path, payload in (("put", f"/orders/{oid}/discount", {"type": "PERCENT", "value": "50"}), ("post", f"/orders/{oid}/discount", {"type": "PERCENT", "value": "50"}),
                                  ("post", f"/orders/{oid}/discount/request", {"type": "PERCENT", "value": "50", "reason": "x"}), ("post", f"/orders/{oid}/confirm", {})):
        r = client.request(method.upper(), f"/api/v1{path}", json=payload, headers=__import__("tests.test_zz_p1_order_preparation_api", fromlist=["H"]).H(client, world, "salesman"))
        assert r.status_code in (403, 404, 405), (method, path, r.status_code)
    assert osql("select discount_amount, final_amount from orders where id = :o", o=oid)[0] == (60, 540)


def test_before_the_office_prepares_the_order_the_salesman_sees_a_server_total_not_a_blank(client, world, flow_on):
    world.stock(world.product, 500)
    oid = create(client, world, "salesman", world.cust1, cases=2).json()["id"]
    d = get(client, world, "salesman", f"/orders/{oid}").json()
    assert Decimal(d["subtotal"]) == Decimal("600") and Decimal(d["finalAmount"]) == Decimal("600") and d["preparationStatus"] != "PREPARED"


# ---- 2. customer eligibility -----------------------------------------------------------------------------------------------------------------------------------

def test_a_salesman_is_offered_and_may_order_only_for_customers_on_his_route(client, world, flow_on):
    world.stock(world.product, 500)
    assert str(world.cust1) in picker_ids(client, world, "salesman", code_of(world.cust1))
    assert str(world.cust2) not in picker_ids(client, world, "salesman", code_of(world.cust2))         # cust2 has no route
    for staff in ("office", "admin"):                                                         # staff see every active customer (searched by code: the shop name is shared with other test rows)
        assert str(world.cust1) in picker_ids(client, world, staff, code_of(world.cust1)) and str(world.cust2) in picker_ids(client, world, staff, code_of(world.cust2))
    before = order_count()
    for call in (lambda: create(client, world, "salesman", world.cust2), lambda: quote(client, world, "salesman", world.cust2)):
        r = call()
        assert r.status_code == 403 and r.json()["code"] == "CUSTOMER_NOT_ON_YOUR_ROUTE", r.text
    assert order_count() == before                                                          # nothing was created
    assert create(client, world, "salesman", world.cust1).status_code == 201
    assert create(client, world, "office", world.cust2).status_code == 201 and create(client, world, "admin", world.cust2).status_code == 201     # staff are not bound by routes
    assert create(client, world, "cust_user2", None).status_code == 201                      # a customer still orders for his own account


@pytest.mark.usefixtures("route_limits")
def test_a_customer_on_a_route_the_salesman_does_not_work_is_not_eligible(client, world, flow_on):
    world.stock(world.product, 500)
    other = osql("insert into routes (route_name, route_code) values ('Other route', :c) returning id", c="O" + uuid.uuid4().hex[:8].upper())[0][0]
    osql("insert into customer_route_assignments (customer_id, route_id, effective_from) values (:c, :r, current_date - 5)", c=world.cust2, r=other)
    assert create(client, world, "salesman", world.cust2).status_code == 403
    assert str(world.cust2) not in picker_ids(client, world, "salesman", code_of(world.cust2))


@pytest.mark.usefixtures("route_limits")
def test_the_assignment_dates_and_customer_status_decide_eligibility(client, world, flow_on):
    world.stock(world.product, 500)
    assert create(client, world, "salesman", world.cust1).status_code == 201
    osql("update salesman_route_assignments set effective_to = current_date - 1, effective_from = current_date - 40 where salesman_id = :s", s=world.salesman)   # his assignment has ended
    r = create(client, world, "salesman", world.cust1)
    assert r.status_code == 403 and r.json()["code"] == "CUSTOMER_NOT_ON_YOUR_ROUTE"
    assert str(world.cust1) not in picker_ids(client, world, "salesman", code_of(world.cust1))
    osql("update salesman_route_assignments set effective_to = null where salesman_id = :s", s=world.salesman)
    assert create(client, world, "salesman", world.cust1).status_code == 201
    osql("update customers set status = 'INACTIVE' where id = :c", c=world.cust1)                                                                     # an inactive customer is not offered
    assert create(client, world, "salesman", world.cust1).status_code == 403
    assert create(client, world, "office", world.cust1).status_code in (403, 409, 422)                                                                  # nor to staff


@pytest.mark.usefixtures("route_limits")
def test_an_ALL_routes_assignment_reaches_every_customer_that_has_a_current_route_and_still_not_one_without(client, world, flow_on):
    world.stock(world.product, 500)
    other = osql("insert into routes (route_name, route_code) values ('Far route', :c) returning id", c="F" + uuid.uuid4().hex[:8].upper())[0][0]
    osql("insert into customer_route_assignments (customer_id, route_id, effective_from) values (:c, :r, current_date - 5)", c=world.cust2, r=other)
    osql("update salesman_route_assignments set effective_to = current_date - 1, effective_from = current_date - 40 where salesman_id = :s", s=world.salesman)
    assert create(client, world, "salesman", world.cust2).status_code == 403
    osql("insert into salesman_route_assignments (salesman_id, route_id, assignment_mode, effective_from) values (:s, null, 'ALL', current_date - 1)", s=world.salesman)
    assert create(client, world, "salesman", world.cust2).status_code == 201 and create(client, world, "salesman", world.cust1).status_code == 201
    osql("update customer_route_assignments set effective_to = current_date - 1, effective_from = current_date - 40 where customer_id = :c", c=world.cust2)   # now cust2 has no current route
    assert create(client, world, "salesman", world.cust2).status_code == 403


@pytest.mark.usefixtures("route_limits")
def test_the_eligibility_rule_is_the_database_rule_so_a_direct_call_cannot_bypass_it(client, world, flow_on):
    world.stock(world.product, 500)
    from tests.conftest import app_conn, run
    with app_conn(user_id=world.salesman, role="SALESMAN", auth=True) as c:
        assert run(c, "select app_salesman_can_order_for(:c)", c=world.cust1)[0][0] is True
        assert run(c, "select app_salesman_can_order_for(:c)", c=world.cust2)[0][0] is False
        assert [r[0] for r in run(c, "select id from order_customer_picker(null, 50)")] == [world.cust1]


# ---- 3. the ordering workspace's product cards ------------------------------------------------------------------------------------------------------------------------

def test_the_order_catalogue_carries_each_products_picture_reference_for_every_role_that_orders(client, world, flow_on):
    for who in ("office", "admin", "salesman", "cust_user1"):
        r = get(client, world, who, "/orders/catalogue", inStockOnly="false")
        assert r.status_code == 200, (who, r.text)
        rows = r.json()
        assert rows and all("imageFileId" in p for p in rows), who                      # null when the product has no picture; never a URL or a price field the role may not see
        assert not any(k in p for p in rows for k in ("costPrice", "unitCost", "margin")), who


def test_the_order_catalogue_pages_through_every_product_without_gaps_or_repeats(client, world, flow_on):
    def page(**q):
        r = get(client, world, "admin", "/orders/catalogue", inStockOnly="false", **q)
        assert r.status_code == 200, r.text
        return [p["productId"] for p in r.json()]
    def walk(size):
        seen, offset = [], 0
        while True:
            chunk = page(limit=size, offset=offset)
            seen += chunk
            if len(chunk) < size:
                return seen
            offset += size
    everything = walk(500)          # the shared test database can hold more products than one page
    assert len(set(everything)) == len(everything)
    assert walk(7) == everything
    assert page(limit=7, offset=len(everything)) == []
