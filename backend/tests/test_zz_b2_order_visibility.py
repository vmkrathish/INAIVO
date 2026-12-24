"""B2: what a salesman and a customer can read of an order, and whose orders they can read. Test database only.

A salesman may see, on the Create Bill quote, the line totals, subtotal and final amount (view-only). On his submitted-order history and the order detail the money stays hidden as before, and none of
the staff-side working figures, the customer's configured default discount, cost or margin, reservation internals, audit notes or discount requests ever reaches him. A customer reads only his own orders."""
import re

from tests.conftest import osql
from tests.test_zz_b1_common_order_path import create
from tests.test_zz_b2_quote_and_picker import set_default
from tests.test_zz_p1_order_preparation_api import get, post, put
from tests.test_zz_p1_order_preparation_db import flow_on  # noqa: F401  (fixture)

# Keys that must never be present anywhere in a salesman's order response (any depth), whatever the order's state.
SALESMAN_NEVER = {
    "pieceMrp", "caseMrp", "pendingPrice", "creditLimit", "balanceDue", "taxAmount", "taxRate", "hsnCode", "lineTotal", "grandTotal", "subtotal", "amount",
    "preparedSubtotal", "defaultDiscountType", "defaultDiscountValue", "billingRev", "internal", "invoiceMismatch", "createdByRole",
    "reservedPieces", "consumedPieces", "releasedPieces", "reservationStatus", "discountReason", "internalRejectionNote", "appliedByName", "confirmedByName", "preparedByName",
}
CUSTOMER_NEVER = {"defaultDiscountType", "defaultDiscountValue", "billingRev", "internal", "invoiceMismatch", "createdByRole", "reservedPieces", "consumedPieces", "releasedPieces",
                  "reservationStatus", "internalRejectionNote", "creditLimit", "pieceMrp", "caseMrp", "pendingPrice"}
COST_LIKE = re.compile(r"cost|margin|profit|purchase", re.I)


def all_keys(o, acc=None):
    acc = set() if acc is None else acc
    if isinstance(o, dict):
        for k, v in o.items():
            acc.add(k)
            all_keys(v, acc)
    elif isinstance(o, list):
        for v in o:
            all_keys(v, acc)
    return acc


def lifecycle_order(client, world, who="salesman"):
    """An order submitted by `who`, then confirmed by the office, with a discount, prepared figure and final amount recorded (the state in which staff-only figures exist)."""
    world.stock(world.product, 500)
    set_default(world, "PERCENT", 10)                         # the customer has a configured default discount BEFORE the order is made, so the order snapshots it
    oid = create(client, world, who, world.cust1, cases=2).json()["id"]
    assert post(client, world, "office", f"/orders/{oid}/confirm", {}).status_code == 200
    osql("update orders set discount_type = 'PERCENT', discount_value = 10, discount_amount = 60, final_amount = 540, prepared_subtotal = 600 where id = :o", o=oid)
    return oid


def test_a_salesman_order_detail_and_history_never_carry_restricted_or_internal_fields(client, world, flow_on):
    oid = lifecycle_order(client, world)
    detail = get(client, world, "salesman", f"/orders/{oid}")
    assert detail.status_code == 200
    listing = all_keys(get(client, world, "salesman", "/orders").json()) | all_keys(get(client, world, "salesman", "/orders", status="CONFIRMED").json())
    assert not (listing & SALESMAN_NEVER), sorted(listing & SALESMAN_NEVER)             # the history LIST carries no money at all
    DETAIL_MONEY = {"lineTotal", "subtotal"}                                            # his own order's detail shows these two (read-only), next to discountAmount and finalAmount
    keys = all_keys(detail.json()) | listing
    assert not (keys & (SALESMAN_NEVER - DETAIL_MONEY)), sorted(keys & (SALESMAN_NEVER - DETAIL_MONEY))
    assert not [k for k in keys if COST_LIKE.search(k)], [k for k in keys if COST_LIKE.search(k)]
    assert not (all_keys(detail.json()) & {"discountType", "discountValue", "defaultDiscountType", "defaultDiscountValue", "discountReason"})   # amounts, never the discount rule
    d = detail.json()
    assert d["reservationEvents"] == [] or all("reservedBy" not in e for e in d["reservationEvents"])     # no staff names in the reservation trail
    assert d["id"] == oid and d["status"] == "CONFIRMED"


def test_a_salesman_cannot_reach_any_discount_request_or_configuration_endpoint(client, world, flow_on):
    oid = lifecycle_order(client, world)
    rid = osql("select id from order_discount_requests limit 1")
    for method, path, payload in (("post", f"/orders/{oid}/discount/request", {"type": "PERCENT", "value": "5", "reason": "please"}), ("post", f"/orders/{oid}/discount/apply-default", {}),
                                  ("post", f"/orders/{oid}/discount/confirm", {}), ("post", f"/orders/{oid}/discount", {}), ("put", f"/orders/{oid}/discount", {"type": "PERCENT", "value": "5"}),
                                  ("get", "/orders/discount-requests", None), ("put", f"/customers/{world.cust1}/default-discount", {"type": "PERCENT", "value": "5"})):
        r = (put(client, world, "salesman", path, payload) if method == "put" else post(client, world, "salesman", path, payload) if method == "post" else get(client, world, "salesman", path))
        assert r.status_code in (403, 404, 405), (method, path, r.status_code)
    if rid:
        assert post(client, world, "salesman", f"/orders/discount-requests/{rid[0][0]}/decide", {"decision": "APPROVE"}).status_code in (403, 404, 405)
    assert osql("select discount_type, discount_amount from orders where id = :o", o=oid)[0] == ("PERCENT", 60)      # nothing changed by those attempts


def test_a_salesman_reads_the_orders_of_route_shops_and_no_other_shops(client, world, flow_on):
    world.stock(world.product, 500)
    staff_order = create(client, world, "office", world.cust1).json()["id"]
    mine = create(client, world, "salesman", world.cust1).json()["id"]
    elsewhere = create(client, world, "office", world.cust2).json()["id"]          # cust2 is on no route he works
    assert get(client, world, "salesman", f"/orders/{staff_order}").status_code == 200
    assert get(client, world, "salesman", f"/orders/{elsewhere}").status_code == 404
    ids = [o["id"] for o in get(client, world, "salesman", "/orders", limit=200).json()["items"]]
    assert mine in ids and staff_order in ids and elsewhere not in ids


def test_a_customer_reads_only_his_own_orders_and_never_staff_internals(client, world, flow_on):
    oid = lifecycle_order(client, world)
    other = create(client, world, "cust_user2").json()["id"]
    own = get(client, world, "cust_user1", f"/orders/{oid}")
    assert own.status_code == 200 and own.json()["id"] == oid
    keys = all_keys(own.json()) | all_keys(get(client, world, "cust_user1", "/orders").json())
    assert not (keys & CUSTOMER_NEVER), sorted(keys & CUSTOMER_NEVER)
    assert not [k for k in keys if COST_LIKE.search(k)]
    # the other customer: cannot read it, cannot see it listed, cannot cancel or act on it
    assert get(client, world, "cust_user2", f"/orders/{oid}").status_code in (403, 404)
    ids2 = [o["id"] for o in get(client, world, "cust_user2", "/orders", limit=200).json()["items"]]
    assert other in ids2 and oid not in ids2
    ids1 = [o["id"] for o in get(client, world, "cust_user1", "/orders", limit=200).json()["items"]]
    assert oid in ids1 and other not in ids1
    for path in (f"/orders/{oid}/cancel", f"/orders/{oid}/confirm", f"/orders/{oid}/discount/request", f"/orders/{oid}/fulfil"):
        assert post(client, world, "cust_user2", path, {"reason": "x"}).status_code in (403, 404, 405), path
    assert osql("select status from orders where id = :o", o=oid)[0][0] == "CONFIRMED"


def test_a_customer_cannot_order_for_someone_else_or_see_the_staff_only_lists(client, world, flow_on):
    world.stock(world.product, 500)
    r = create(client, world, "cust_user1", world.cust2)
    assert r.status_code == 403
    for path in ("/orders/customer-picker", "/orders/discount-requests", "/orders/reservations"):
        assert get(client, world, "cust_user1", path).status_code in (403, 404), path
    for flt in ({"createdBy": "x"}, {"origin": "SALESMAN"}, {"discountStatus": "PENDING"}, {"preparationStatus": "PREPARED"}):
        assert get(client, world, "cust_user1", "/orders", **flt).status_code in (400, 403, 422), flt
