"""Orders vs Deliveries: one authoritative source for "delivered".

order_items.fulfilled_pieces only records what the office RELEASED from stock (order_fulfil, "Record delivery" on an order). What reached the customer's door is recorded by the
salesman's delivery attempts (delivery_items). Orders used to present the released quantity as "delivered", so an order could read 100/100 while its delivery was still Out for
delivery at 0/100. The order endpoints now carry deliveryProgress, read from the delivery records; payment status stays independent of both."""
from tests.conftest import osql  # noqa: F401
from tests.test_deliveries_audit import order_delivery
from tests.test_deliveries_phase1 import get, record, two  # noqa: F401
from tests.test_invoices import agency  # noqa: F401
from tests.test_phase2 import API, H, confirm, fulfil, order, stock_godown


def order_row(client, world, oid, who="office"):
    r = client.get(f"{API}/orders", headers=H(client, world, who), params={"limit": 100})
    assert r.status_code == 200, r.text
    return next(x for x in r.json()["items"] if x["id"] == oid)


def order_detail(client, world, oid, who="office"):
    r = client.get(f"{API}/orders/{oid}", headers=H(client, world, who))
    assert r.status_code == 200, r.text
    return r.json()


def test_a_fulfilled_order_whose_delivery_is_still_out_reads_released_but_not_delivered(client, world, agency):
    o, inv, did, item = order_delivery(client, world)                                   # 2 cases = 18 pieces, dispatched, nothing delivered yet
    assert fulfil(client, world, o["id"]).status_code == 200                            # the office releases the stock: the legacy order model calls this DELIVERED
    row, detail, dlv = order_row(client, world, o["id"]), order_detail(client, world, o["id"]), get(client, world, "office", did).json()
    assert row["status"] == "DELIVERED" and row["fulfilledPieces"] == row["pieces"] == 18          # released: unchanged, still what stock accounting needs
    assert dlv["status"] == "OUT_FOR_DELIVERY" and dlv["deliveredPieces"] == 0 and dlv["totalPieces"] == 18
    for shape in (row, detail):                                                          # the order now tells the same story as the delivery
        assert shape["deliveryProgress"] == {"status": "OUT_FOR_DELIVERY", "deliveryId": did, "deliveryNumber": dlv["deliveryNumber"], "deliveredPieces": 0}
    assert detail["items"][0]["fulfilledPieces"] == 18


def test_the_order_follows_the_door_once_the_salesman_records_the_delivery(client, world, agency):
    o, inv, did, item = order_delivery(client, world)
    assert fulfil(client, world, o["id"]).status_code == 200
    assert record(client, world, "salesman", did, "DELIVERED").status_code == 201
    row = order_row(client, world, o["id"])
    assert row["deliveryProgress"]["status"] == "DELIVERED" and row["deliveryProgress"]["deliveredPieces"] == 18 == get(client, world, "office", did).json()["deliveredPieces"]


def test_a_partial_delivery_shows_only_what_was_handed_over(client, world, agency):
    o, inv, did, item = order_delivery(client, world)
    assert fulfil(client, world, o["id"]).status_code == 200
    line = get(client, world, "office", did).json()["items"][0]
    assert record(client, world, "salesman", did, "PARTIAL", "rest later", [{"itemId": line["id"], "delivered": 10}]).status_code == 201
    p = order_detail(client, world, o["id"])["deliveryProgress"]
    assert p["deliveredPieces"] == 10 == get(client, world, "office", did).json()["deliveredPieces"] and p["status"] != "OUT_FOR_DELIVERY"


def test_payment_status_is_independent_of_delivery_status(client, world, agency):
    o, inv, did, item = order_delivery(client, world)
    assert fulfil(client, world, o["id"]).status_code == 200
    before = order_row(client, world, o["id"])["paymentStatus"]
    assert record(client, world, "salesman", did, "DELIVERED").status_code == 201
    assert order_row(client, world, o["id"])["paymentStatus"] == before == "UNPAID"       # delivering does not pay, and an unpaid order is still delivered


def test_an_order_with_no_delivery_has_no_delivery_progress_and_keeps_the_released_quantity(client, world, agency):
    stock_godown(client, world, 90)
    o = order(client, world, cases=1).json()
    assert confirm(client, world, o["id"]).status_code == 200
    assert fulfil(client, world, o["id"]).status_code == 200
    row = order_row(client, world, o["id"])
    assert row["deliveryProgress"] is None and row["fulfilledPieces"] == row["pieces"]
    assert order_detail(client, world, o["id"])["deliveryProgress"] is None


def test_the_customer_sees_the_same_delivery_progress_for_their_own_order(client, world, agency):
    o, inv, did, item = order_delivery(client, world)
    assert fulfil(client, world, o["id"]).status_code == 200
    p = order_detail(client, world, o["id"], who="cust_user1")["deliveryProgress"]
    assert p["status"] == "OUT_FOR_DELIVERY" and p["deliveredPieces"] == 0
