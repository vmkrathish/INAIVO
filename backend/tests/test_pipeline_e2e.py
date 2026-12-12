"""The whole pipeline in one story, with every role, the stock ledger checked at each step:

Order -> confirmation -> reminder -> fulfilment (the only stock release) -> invoice -> dispatch -> delivery -> partial / failed attempts -> office closure
-> a new linked dispatch for the remainder -> delivered -> history. Also: the field-sale (bill request) path needs no delivery, a manual invoice moves no stock
when it is delivered, and two simultaneous dispatches of one invoice make exactly one delivery.
"""
from concurrent.futures import ThreadPoolExecutor

from tests.conftest import osql
from tests.test_deliveries_phase1 import get, key, record, two  # noqa: F401  (two is a fixture)
from tests.test_dispatch import create
from tests.test_invoices import agency  # noqa: F401  (fixture)
from tests.test_order_reminders import MON, TUE_10, clean_settings, rem, run  # noqa: F401  (clean_settings is an autouse fixture)
from tests.test_phase2 import API, H, bal, bill_to_sale, confirm, fulfil, load_vehicle, order, stock_godown


def ledger_ok():
    """No negative balance, and every balance equals the sum of its movements."""
    assert osql("select count(*) from stock_balances where quantity_pieces < 0")[0][0] == 0
    drift = osql("""select count(*) from (select m.product_id, m.stock_location_id, sum(m.quantity_delta_pieces) s from stock_movements m group by 1, 2) l
                    left join stock_balances b on b.product_id = l.product_id and b.stock_location_id = l.stock_location_id where coalesce(b.quantity_pieces, 0) <> l.s""")[0][0]
    assert drift == 0


def movements_total():
    return osql("select count(*) from stock_movements")[0][0]


def test_order_to_history_with_every_role_and_a_consistent_ledger(client, world, agency):
    stock_godown(client, world, 90)
    start = bal(world.godown, world.product)

    # --- the customer places an order; only staff can confirm it
    o = order(client, world, cases=2).json()
    oid = o["id"]
    assert client.get(f"{API}/orders/{oid}", headers=H(client, world, "cust_user2")).status_code in (403, 404)       # another customer sees nothing
    assert confirm(client, world, oid, who="cust_user1").status_code == 403
    assert confirm(client, world, oid, who="salesman").status_code in (403, 404)
    assert confirm(client, world, oid).status_code == 200
    osql("update orders set created_at = cast(:t as timestamptz) where id = :o", t=MON, o=oid)
    assert bal(world.godown, world.product) == start                                                                # reserved, not released

    # --- reminders: the day after, for an order nobody has dispatched, with no delivery invented
    run(TUE_10)
    assert rem(oid) == [(1, "FIRST_DAY", "SENT")]
    assert osql("select count(*) from deliveries where order_id = :o", o=oid)[0][0] == 0

    # --- fulfilment is the one place stock leaves; a replay of the same key does not deduct again
    assert fulfil(client, world, oid, who="salesman").status_code == 403
    k = key()
    first = fulfil(client, world, oid, k=k)
    assert first.status_code in (200, 201), first.text
    again = fulfil(client, world, oid, k=k)
    assert again.status_code in (200, 201)
    assert bal(world.godown, world.product) == start - 18
    assert osql("select count(*) from stock_movements where movement_type = 'SALE_ORDER_OUT' and reference_id in (select id from order_fulfilments where order_id = :o)", o=oid)[0][0] == 1
    ledger_ok()
    after_fulfil = movements_total()

    # --- invoice, then dispatch: neither touches stock
    inv = client.post(f"{API}/orders/{oid}/invoice", headers=H(client, world, "office"))
    assert inv.status_code in (200, 201), inv.text
    inv = inv.json()["invoice"]
    dk = key()
    assert create(client, world, [inv["id"]], world.vehicle, who="cust_user1", key=key()).status_code == 403
    d = create(client, world, [inv["id"]], world.vehicle, key=dk)
    assert d.status_code == 201, d.text
    replay = create(client, world, [inv["id"]], world.vehicle, key=dk)
    assert replay.status_code in (200, 201) and replay.json()["id"] == d.json()["id"]
    dispatch = d.json()["id"]
    first_delivery = str(osql("select id from deliveries where invoice_id = :i", i=inv["id"])[0][0])
    assert osql("select count(*) from deliveries where invoice_id = :i", i=inv["id"])[0][0] == 1
    assert rem(oid) == [(1, "FIRST_DAY", "STOPPED")]                                                                 # on a dispatch: the delivery's own reminders take over
    assert movements_total() == after_fulfil

    # --- delivery: who may see and act
    assert client.get(f"{API}/deliveries/{first_delivery}", headers=H(client, world, "cust_user1")).status_code in (403, 404)
    item = get(client, world, "salesman", first_delivery).json()["items"][0]
    assert item["quantityPieces"] == 18
    assert record(client, world, "salesman", first_delivery, "PARTIAL", "customer took half", [{"itemId": item["id"], "delivered": 9}]).status_code == 201
    for n in range(2):
        assert record(client, world, "salesman", first_delivery, "FAILED", f"shop closed {n}").status_code == 201
    d1 = get(client, world, "office", first_delivery).json()
    assert d1["attemptsUsed"] == 3 and d1["reviewRequired"] is True and d1["deliveredPieces"] == 9 and d1["outstandingPieces"] == 9
    assert client.post(f"{API}/deliveries/{first_delivery}/review", headers=H(client, world, "salesman"), json={"decision": "CLOSE", "note": "x"}).status_code == 403
    closed = client.post(f"{API}/deliveries/{first_delivery}/review", headers=H(client, world, "office"), json={"decision": "CLOSE", "note": "customer will not take the rest"})
    assert closed.status_code == 200, closed.text
    assert closed.json()["closureKind"] == "CLOSED_UNDELIVERED" and closed.json()["closedUndeliveredPieces"] == 9
    done = client.post(f"{API}/dispatches/{dispatch}/complete", headers=H(client, world, "admin"))
    assert done.status_code == 200, done.text
    assert movements_total() == after_fulfil and bal(world.godown, world.product) == start - 18                       # no restock, no extra deduction
    ledger_ok()

    # --- the office authorises a new dispatch: a NEW delivery linked to the old one, for the 9 pieces still owed
    d2 = create(client, world, [inv["id"]], world.vehicle, key=key())
    assert d2.status_code == 201, d2.text
    rows = osql("select id from deliveries where invoice_id = :i and id <> :o", i=inv["id"], o=first_delivery)
    assert len(rows) == 1
    second = str(rows[0][0])
    n = get(client, world, "office", second).json()
    assert n["previousDeliveryId"] == first_delivery and n["totalPieces"] == 9 and n["attemptsUsed"] == 0
    assert record(client, world, "salesman", second, "DELIVERED").status_code == 201
    assert record(client, world, "salesman", first_delivery, "DELIVERED").status_code == 409                          # a closed record is never reopened

    # --- history and totals
    old = get(client, world, "office", first_delivery).json()
    assert old["nextDeliveryId"] == second and old["closureKind"] == "CLOSED_UNDELIVERED" and old["attemptsUsed"] == 3 and len(old["attempts"]) == 3
    assert get(client, world, "office", second).json()["status"] == "DELIVERED"
    total = osql("select coalesce(sum(di.delivered_quantity_pieces), 0) from delivery_items di join deliveries d on d.id = di.delivery_id where d.invoice_id = :i", i=inv["id"])[0][0]
    assert total == 18                                                                                                # exactly the invoice quantity, across both deliveries
    assert client.get(f"{API}/orders/{oid}", headers=H(client, world, "office")).json()["status"] == "DELIVERED"
    assert osql("select count(*) from stock_movements where reference_id in (select ai.id from delivery_attempt_items ai join delivery_attempts a on a.id = ai.attempt_id join deliveries d on d.id = a.delivery_id where d.invoice_id = :i)", i=inv["id"])[0][0] == 0   # no movement hangs off any delivery attempt of this invoice
    assert movements_total() == after_fulfil and bal(world.godown, world.product) == start - 18
    ledger_ok()

    # --- nothing left to remind about
    run("2026-11-05 04:30:00+00"); run("2026-11-06 04:30:00+00")
    assert rem(oid) == [(1, "FIRST_DAY", "STOPPED")]


def test_a_field_sale_needs_no_delivery_and_no_reminder(client, world, agency):
    stock_godown(client, world, 100)
    load_vehicle(client, world, 40)
    posted = bill_to_sale(client, world)
    oid = posted["orderId"]
    assert osql("select count(*) from deliveries where order_id = :o", o=oid)[0][0] == 0
    run(TUE_10)
    assert rem(oid) == []                                                                                             # already handed over: nothing to dispatch
    ledger_ok()


def test_delivering_a_manual_invoice_moves_no_stock_while_posting_is_off(client, world, two):
    before = movements_total()
    assert record(client, world, "salesman", two["dA"], "DELIVERED").status_code == 201
    item = get(client, world, "salesman", two["dB"]).json()["items"][0]
    assert record(client, world, "salesman", two["dB"], "PARTIAL", "took some", [{"itemId": item["id"], "delivered": 5, "returned": 2}]).status_code == 201
    assert movements_total() == before                                                                                # no deduction, and the 2 returned pieces are not restocked
    ledger_ok()


def test_two_simultaneous_dispatches_of_one_invoice_make_exactly_one_delivery(client, world, agency):
    stock_godown(client, world, 90)
    o = order(client, world, cases=1).json()
    assert confirm(client, world, o["id"]).status_code == 200
    assert fulfil(client, world, o["id"]).status_code in (200, 201)
    inv = client.post(f"{API}/orders/{o['id']}/invoice", headers=H(client, world, "office")).json()["invoice"]
    keys = [key(), key(), key()]
    with ThreadPoolExecutor(3) as ex:
        codes = [r.status_code for r in ex.map(lambda k: create(client, world, [inv["id"]], world.vehicle, key=k), keys)]
    assert codes.count(201) == 1 and all(c in (201, 409) for c in codes), codes
    assert osql("select count(*) from deliveries where invoice_id = :i", i=inv["id"])[0][0] == 1
    assert osql("select count(*) from delivery_events e join deliveries d on d.id = e.delivery_id where d.invoice_id = :i and e.event = 'CREATED'", i=inv["id"])[0][0] == 1
    ledger_ok()


def test_goods_returned_at_the_door_are_not_put_back_on_a_dispatch_or_restocked_automatically(client, world, two):
    """Conservative by design (decision D3): a delivery that ends with pieces returned at the door stays closed. Its stop stays DELIVERED, so no new dispatch is offered
    and no stock is posted; the returns workflow decides what happens to those pieces."""
    before = movements_total()
    item = get(client, world, "salesman", two["dB"]).json()["items"][0]
    assert record(client, world, "salesman", two["dB"], "PARTIAL", "took some", [{"itemId": item["id"], "delivered": 9}]).status_code == 201
    assert record(client, world, "salesman", two["dB"], "PARTIAL", "rest returned", [{"itemId": item["id"], "delivered": 4, "returned": 2}]).status_code == 201
    d = get(client, world, "office", two["dB"]).json()
    assert d["closedAt"] and d["closureKind"] == "RETURNED_AT_DOOR" and d["returnedPieces"] == 2
    assert record(client, world, "salesman", two["dA"], "DELIVERED").status_code == 201
    assert client.post(f"{API}/dispatches/{two['dispatch']['id']}/complete", headers=H(client, world, "admin")).status_code == 200
    again = create(client, world, [two["B"]["id"]], world.vehicle, key=key())
    assert again.status_code == 409, again.text
    assert osql("select count(*) from deliveries where invoice_id = :i", i=two["B"]["id"])[0][0] == 1
    assert movements_total() == before
    ledger_ok()
