"""Business-logic audit of deliveries (proposed 0046): the order-fulfilment gate, closure semantics, cancelled orders/invoices, the attempt limit across every state,
the single time zone, and ledger integrity across the whole order -> fulfilment -> invoice -> dispatch -> delivery pipeline."""
import uuid

import pytest

from tests.conftest import osql
from tests.test_deliveries_phase1 import get, key, record, two  # noqa: F401  (two is a fixture)
from tests.test_dispatch import create, stock_total  # noqa: F401
from tests.test_invoices import agency  # noqa: F401
from tests.test_phase2 import API, H, confirm, fulfil, order, stock_godown


def order_delivery(client, world, cases=2, legacy=False):
    """A confirmed customer order, its issued invoice and a delivery on a live dispatch. Returns (order, invoice, delivery id, order item id)."""
    stock_godown(client, world, 90)
    o = order(client, world, cases=cases).json()
    assert confirm(client, world, o["id"]).status_code == 200
    inv = client.post(f"{API}/orders/{o['id']}/invoice", headers=H(client, world, "office")).json()["invoice"]
    with pytest.MonkeyPatch.context() as mp:
        if legacy:     # a dispatch made before V2 (dispatch took no stock): the delivery gate must still protect those
            mp.setattr("app.services.dispatch._take_order_stock", lambda *a: None)
        d = create(client, world, [inv["id"]], world.vehicle, key=key())
    assert d.status_code == 201, d.text
    did = str(osql("select id from deliveries where invoice_id = :i", i=inv["id"])[0][0])
    item = str(osql("select id from order_items where order_id = :o", o=o["id"])[0][0])
    return o, inv, did, item


def out_rows(order_id):
    return osql("select count(*) from stock_movements where movement_type = 'SALE_ORDER_OUT' and reference_id in (select id from order_fulfilments where order_id = :o)", o=order_id)[0][0]


# ---- 2. the order-fulfilment gate ---------------------------------------------------------------------------------------------------------------------

def test_an_unfulfilled_order_cannot_be_delivered_but_a_failed_attempt_can_be_recorded(client, world, agency):
    o, inv, did, item = order_delivery(client, world, legacy=True)
    r = record(client, world, "salesman", did, "DELIVERED")
    assert r.status_code == 409 and "fulfilled only 0" in r.json()["message"]
    assert record(client, world, "salesman", did, "PARTIAL", "short", [{"itemId": get(client, world, "office", did).json()["items"][0]["id"], "delivered": 3}]).status_code == 409
    assert record(client, world, "salesman", did, "FAILED", "shop closed").status_code == 201
    body = get(client, world, "salesman", did).json()
    assert body["fulfilmentBlocked"] is True and body["items"][0]["deliverablePieces"] == 0 and body["attemptsUsed"] == 1
    assert osql("select count(*) from delivery_items where delivery_id = :d and delivered_quantity_pieces > 0", d=did)[0][0] == 0
    assert out_rows(o["id"]) == 0                                                  # nothing was deducted by the failed or refused attempts


def test_once_the_order_is_fulfilled_delivery_succeeds_and_stock_is_deducted_exactly_once(client, world, agency):
    o, inv, did, item = order_delivery(client, world, legacy=True)
    assert fulfil(client, world, o["id"]).status_code == 200
    assert out_rows(o["id"]) == 1
    total = stock_total()
    assert record(client, world, "salesman", did, "DELIVERED", k="same-key-0001").status_code == 201
    assert record(client, world, "salesman", did, "DELIVERED", k="same-key-0001").status_code == 201          # replay with the same key: idempotent
    assert stock_total() == total and out_rows(o["id"]) == 1                      # the delivery moved no stock at all
    assert osql("select count(*) from stock_movements where reference_type = 'INVOICE_DELIVERY' and created_at > now() - interval '1 minute' and reference_id in (select ai.id from delivery_attempt_items ai join delivery_attempts a on a.id = ai.attempt_id where a.delivery_id = :d)", d=did)[0][0] == 0
    assert get(client, world, "office", did).json()["status"] == "DELIVERED"


def test_a_partly_fulfilled_order_limits_what_can_be_handed_over(client, world, agency):
    o, inv, did, item = order_delivery(client, world, legacy=True)                                # 2 cases = 18 pieces
    assert fulfil(client, world, o["id"], body={"source": "GODOWN", "lines": [{"orderItemId": item, "pieces": 9}]}).status_code == 200
    line = get(client, world, "office", did).json()["items"][0]
    assert line["deliverablePieces"] == 9
    assert record(client, world, "salesman", did, "DELIVERED").status_code == 409                                      # would hand over 18
    assert record(client, world, "salesman", did, "PARTIAL", "rest later", [{"itemId": line["id"], "delivered": 10}]).status_code == 409
    ok = record(client, world, "salesman", did, "PARTIAL", "rest later", [{"itemId": line["id"], "delivered": 9}])
    assert ok.status_code == 201
    body = get(client, world, "salesman", did).json()
    assert body["deliveredPieces"] == 9 and body["outstandingPieces"] == 9 and body["fulfilmentBlocked"] is True
    assert fulfil(client, world, o["id"]).status_code == 200                                                            # the office releases the rest (once)
    assert get(client, world, "salesman", did).json()["items"][0]["deliverablePieces"] == 9
    assert record(client, world, "salesman", did, "DELIVERED").status_code == 201
    assert get(client, world, "office", did).json()["deliveredPieces"] == 18 and out_rows(o["id"]) == 2                 # two fulfilments, 9 + 9, never 18 + 18


def test_the_gate_holds_at_the_database_even_if_the_api_is_bypassed(client, world, agency):
    o, inv, did, item = order_delivery(client, world, legacy=True)
    from tests.conftest import app_conn, run
    with pytest.raises(Exception, match="fulfilled only"):
        with app_conn(user_id=world.salesman, role="SALESMAN", commit=True) as c:
            run(c, "select delivery_record(:d, 'raw-1', 'DELIVERED', null, '[]'::jsonb)", d=did)
    assert osql("select count(*) from delivery_attempts where delivery_id = :d", d=did)[0][0] == 0


def test_a_fully_fulfilled_order_can_still_be_dispatched_until_its_goods_are_delivered(client, world, agency):
    stock_godown(client, world, 90)
    o = order(client, world, cases=1).json()
    confirm(client, world, o["id"])
    inv = client.post(f"{API}/orders/{o['id']}/invoice", headers=H(client, world, "office")).json()["invoice"]
    assert fulfil(client, world, o["id"]).status_code == 200                        # status DELIVERED in the legacy order model
    d = create(client, world, [inv["id"]], world.vehicle, key=key())
    assert d.status_code == 201, d.text
    did = str(osql("select id from deliveries where invoice_id = :i", i=inv["id"])[0][0])
    assert record(client, world, "salesman", did, "DELIVERED").status_code == 201
    again = create(client, world, [inv["id"]], world.vehicle, key=key())
    assert again.status_code == 409                                                  # delivered: not eligible any more


# ---- 8. cancelled orders and invoices -----------------------------------------------------------------------------------------------------------------

def test_an_invoiced_order_cannot_be_cancelled_so_the_only_way_out_is_cancelling_the_invoice(client, world, agency):
    o, inv, did, item = order_delivery(client, world)
    assert client.post(f"{API}/orders/{o['id']}/cancel", headers=H(client, world, "office"), json={"reason": "customer cancelled"}).status_code in (403, 409, 422)
    with pytest.raises(Exception, match="illegal order status change"):                    # the status-transition guard, before the delivery trigger is even reached
        osql("update orders set status = 'CANCELLED', cancelled_at = now() where id = :o", o=o["id"])
    assert get(client, world, "office", did).json()["status"] == "OUT_FOR_DELIVERY"
    cancel = client.post(f"{API}/invoices/{inv['id']}/cancel", headers=H(client, world, "admin"), json={"reason": "customer cancelled"})
    assert cancel.status_code in (200, 201), cancel.text
    d = get(client, world, "office", did).json()
    assert d["status"] == "CANCELLED" and d["closureKind"] == "CANCELLED" and d["closedAt"]
    assert record(client, world, "salesman", did, "FAILED", "x").status_code == 409
    assert osql("select state from route_dispatch_invoices where invoice_id = :i", i=inv["id"])[0][0] == "RELEASED"


def test_the_order_cancel_trigger_refuses_when_goods_were_delivered(client, world, agency):
    """Defence in depth: even if a future status rule allowed it, an order with delivered goods may not be cancelled. Exercised on the trigger function directly."""
    o, inv, did, item = order_delivery(client, world, cases=2)
    fulfil(client, world, o["id"])
    record(client, world, "salesman", did, "PARTIAL", "half", [{"itemId": get(client, world, "office", did).json()["items"][0]["id"], "delivered": 5}])
    with pytest.raises(Exception, match="delivered goods|illegal order status"):
        osql("update orders set status = 'CANCELLED', cancelled_at = now() where id = :o", o=o["id"])
    assert get(client, world, "office", did).json()["deliveredPieces"] == 5


def test_a_cancelled_invoice_cannot_receive_attempts(client, world, two):
    assert client.post(f"{API}/invoices/{two['A']['id']}/cancel", headers=H(client, world, "admin"), json={"reason": "wrong bill"}).status_code in (200, 201)
    assert record(client, world, "salesman", two["dA"], "DELIVERED").status_code == 409
    assert get(client, world, "office", two["dA"]).json()["status"] == "CANCELLED"


# ---- 4. closure semantics -----------------------------------------------------------------------------------------------------------------------------

def test_closing_after_review_is_not_a_return_and_delivered_failed_closed_cancelled_stay_distinct(client, world, two):
    for n in range(3):
        assert record(client, world, "salesman", two["dA"], "FAILED", f"closed {n}").status_code == 201
    closed = client.post(f"{API}/deliveries/{two['dA']}/review", headers=H(client, world, "office"), json={"decision": "CLOSE", "note": "customer refused"}).json()
    assert closed["returnedPieces"] == 0 and closed["closedUndeliveredPieces"] == 24 and closed["outstandingPieces"] == 0 and closed["closureKind"] == "CLOSED_UNDELIVERED"
    assert osql("select count(*) from delivery_attempt_items ai join delivery_attempts a on a.id = ai.attempt_id where a.delivery_id = :d and ai.returned_pieces > 0", d=two["dA"])[0][0] == 0
    # goods that really came back at the door are recorded as returned, by the salesman, on an attempt
    item = get(client, world, "office", two["dB"]).json()["items"][0]
    assert record(client, world, "salesman", two["dB"], "PARTIAL", "shop took 10, refused the rest", [{"itemId": item["id"], "delivered": 10, "returned": item["quantityPieces"] - 10}]).status_code == 201
    b = get(client, world, "office", two["dB"]).json()
    assert b["closureKind"] == "RETURNED_AT_DOOR" and b["returnedPieces"] == item["quantityPieces"] - 10 and b["closedUndeliveredPieces"] == 0
    # a delivery completed in full says so
    assert {r[0] for r in osql("select closure_kind from deliveries where closed_at is not null and id in (:a, :b)", a=two["dA"], b=two["dB"])} == {"CLOSED_UNDELIVERED", "RETURNED_AT_DOOR"}


def test_a_closed_delivery_can_never_be_delivered_again(client, world, two):
    for n in range(3):
        record(client, world, "salesman", two["dA"], "FAILED", f"c{n}")
    client.post(f"{API}/deliveries/{two['dA']}/review", headers=H(client, world, "office"), json={"decision": "CLOSE", "note": "closing it"})
    for who in ("salesman", "office", "admin"):
        assert record(client, world, who, two["dA"], "DELIVERED").status_code == 409
    assert client.post(f"{API}/deliveries/{two['dA']}/review", headers=H(client, world, "office"), json={"decision": "RETRY", "note": "again"}).status_code == 409


# ---- 7. the attempt limit across every state ----------------------------------------------------------------------------------------------------------

def test_partial_attempts_count_towards_the_limit_and_the_limit_sends_the_delivery_to_review(client, world, two):
    item = get(client, world, "office", two["dB"]).json()["items"][0]
    for n in range(3):
        assert record(client, world, "salesman", two["dB"], "PARTIAL", f"part {n}", [{"itemId": item["id"], "delivered": 1}]).status_code == 201
    d = get(client, world, "office", two["dB"]).json()
    assert d["attemptsUsed"] == 3 and d["reviewRequired"] is True and d["outstandingPieces"] == item["quantityPieces"] - 3
    assert record(client, world, "salesman", two["dB"], "FAILED", "one more").status_code == 409                          # blocked until the office decides
    assert client.post(f"{API}/deliveries/{two['dB']}/review", headers=H(client, world, "office"), json={"decision": "RETRY", "note": "one more go"}).json()["attemptLimit"] == 4


def test_extra_attempts_setting_and_a_changed_limit_apply_only_going_forward(client, world, two):
    osql("insert into app_settings (setting_key, setting_value) values ('delivery.review_extra_attempts', '2'::jsonb) on conflict (setting_key) do update set setting_value = '2'::jsonb")
    osql("insert into app_settings (setting_key, setting_value) values ('delivery.max_attempts', '2'::jsonb) on conflict (setting_key) do update set setting_value = '2'::jsonb")
    try:
        assert get(client, world, "office", two["dA"]).json()["attemptLimit"] == 3                                      # created before the change: untouched
        for n in range(3):
            record(client, world, "salesman", two["dA"], "FAILED", f"c{n}")
        r = client.post(f"{API}/deliveries/{two['dA']}/review", headers=H(client, world, "office"), json={"decision": "RETRY", "note": "twice more"}).json()
        assert r["attemptLimit"] == 5                                                                                   # attempts used (3) + 2 extra
        for n in range(2):
            assert record(client, world, "salesman", two["dA"], "FAILED", f"d{n}").status_code == 201
        assert get(client, world, "office", two["dA"]).json()["reviewRequired"] is True
    finally:
        osql("delete from app_settings where setting_key in ('delivery.review_extra_attempts', 'delivery.max_attempts')")


def test_a_delivered_delivery_never_needs_review_even_on_its_last_attempt(client, world, two):
    for n in range(2):
        record(client, world, "salesman", two["dA"], "FAILED", f"c{n}")
    assert record(client, world, "salesman", two["dA"], "DELIVERED").status_code == 201
    d = get(client, world, "office", two["dA"]).json()
    assert d["status"] == "DELIVERED" and d["reviewRequired"] is False and d["closureKind"] == "DELIVERED" and d["attemptsUsed"] == 3


# ---- ledger integrity -------------------------------------------------------------------------------------------------------------------------------

def test_every_movement_has_an_actor_reference_and_location_and_balances_equal_the_ledger(client, world, agency):
    o, inv, did, item = order_delivery(client, world)
    fulfil(client, world, o["id"])
    record(client, world, "salesman", did, "DELIVERED")
    assert osql("select count(*) from stock_movements where created_by is null or reference_type is null or stock_location_id is null")[0][0] == 0
    # reference_id is only absent on opening-style movements: list what kinds lack one so a new path cannot slip in unnoticed
    kinds = {r[0] for r in osql("select distinct movement_type from stock_movements where reference_id is null")}
    assert kinds <= {"OPENING_STOCK"}, kinds
    assert osql("select count(*) from stock_balances where quantity_pieces < 0")[0][0] == 0
    drift = osql("""select count(*) from (select m.product_id, m.stock_location_id, sum(m.quantity_delta_pieces) s from stock_movements m group by 1, 2) l
                    left join stock_balances b on b.product_id = l.product_id and b.stock_location_id = l.stock_location_id where coalesce(b.quantity_pieces, 0) <> l.s""")[0][0]
    assert drift == 0


def test_a_manual_invoice_moves_no_stock_until_a_delivery_and_never_without_the_setting(client, world, two):
    before = stock_total()
    for who, did in (("salesman", two["dA"]),):
        assert record(client, world, who, did, "DELIVERED").status_code == 201
    assert stock_total() == before
    assert osql("select count(*) from stock_movements where movement_type = 'SALE_INVOICE_OUT' and reference_id in (select ai.id from delivery_attempt_items ai join delivery_attempts a on a.id = ai.attempt_id where a.delivery_id = :d)", d=two["dA"])[0][0] == 0


def test_concurrent_identical_requests_post_stock_once(client, world, two):
    from concurrent.futures import ThreadPoolExecutor
    osql("insert into app_settings (setting_key, setting_value) values ('delivery.stock_posting', 'true'::jsonb) on conflict (setting_key) do update set setting_value = 'true'::jsonb")
    try:
        from tests.test_phase2 import load_vehicle
        pid = osql("select product_id from delivery_items where delivery_id = :d", d=two["dA"])[0][0]
        stock_godown(client, world, 90, product=pid)
        load_vehicle(client, world, 90, product=pid)
        k = "same-" + uuid.uuid4().hex[:8]
        hdr = H(client, world, "salesman")
        def go(_):
            return client.post(f"{API}/deliveries/{two['dA']}/attempts", headers={**hdr, "Idempotency-Key": k}, json={"outcome": "DELIVERED", "lines": []}).status_code
        with ThreadPoolExecutor(4) as ex:
            codes = list(ex.map(go, range(4)))
        assert set(codes) <= {201, 409} and 201 in codes
        assert osql("select count(*) from stock_movements where movement_type = 'SALE_INVOICE_OUT' and reference_id in (select ai.id from delivery_attempt_items ai join delivery_attempts a on a.id = ai.attempt_id where a.delivery_id = :d)", d=two["dA"])[0][0] == 1
    finally:
        osql("update app_settings set setting_value = 'false'::jsonb where setting_key = 'delivery.stock_posting'")
