"""Order reminders and linked re-delivery (proposed 0047).

* A confirmed order that has not been put on a dispatch gets the same reminders as a delivery (first one the day after it was placed, repeats only after acknowledgement), without any
  delivery record being invented for it. Dispatching, cancelling or delivering it stops them. Time is injected so every case is deterministic (agency time zone Asia/Kolkata).
* After a delivery is closed, a new dispatch creates a NEW delivery linked to the old one; the old record is untouched and the new one carries only what was not delivered.
"""
import threading

import pytest

from tests.conftest import osql, owner_ctx_conn, run as sqlrun
from tests.test_deliveries_phase1 import get, key, record, two  # noqa: F401  (two is a fixture)
from tests.test_dispatch import create
from tests.test_invoices import agency  # noqa: F401
from tests.test_phase2 import API, H, confirm, order, stock_godown

MON = "2026-11-02 04:00:00+00"            # Monday 09:30 IST: the order is placed
MON_EVENING = "2026-11-02 08:00:00+00"    # same day, 13:30 IST
TUE_10 = "2026-11-03 04:30:00+00"         # Tuesday 10:00 IST


def run(at):
    return osql("select order_reminders_run(cast(:t as timestamptz))", t=at)[0][0]


def rem(o):
    return osql("select sequence, reminder_type, status from order_reminders where order_id = :o order by sequence", o=o)


@pytest.fixture(autouse=True)
def clean_settings():
    yield
    osql("update agency_profile set timezone = 'Asia/Kolkata'")
    for k in ("reminders.quiet_start", "reminders.quiet_end", "reminders.working_days", "reminders.interval_hours", "reminders.max_repeats", "notifications.delivery_reminder"):
        osql("update app_settings set setting_value = 'null'::jsonb where setting_key = :k", k=k)


@pytest.fixture
def placed(client, world, agency):
    """A confirmed order, placed on Monday morning and not dispatched."""
    stock_godown(client, world, 90)
    o = order(client, world, cases=2).json()
    assert confirm(client, world, o["id"]).status_code == 200
    osql("update orders set created_at = cast(:t as timestamptz) where id = :o", t=MON, o=o["id"])
    return o


# ---- generation ---------------------------------------------------------------------------------------------------------------------------------------

def test_no_reminder_on_the_day_then_one_the_next_morning_and_never_twice_and_no_delivery_is_invented(client, world, placed):
    o = placed["id"]
    run(MON_EVENING)
    assert rem(o) == []                                                              # same day
    run(TUE_10)
    assert rem(o) == [(1, "FIRST_DAY", "SENT")]
    before = osql("select count(*) from notifications where reference_type = 'ORDER' and reference_id = :o", o=o)[0][0]
    assert before >= 2                                                               # office and admin each got it once
    run(TUE_10); run("2026-11-03 04:31:00+00")
    assert rem(o) == [(1, "FIRST_DAY", "SENT")]
    assert osql("select count(*) from notifications where reference_type = 'ORDER' and reference_id = :o", o=o)[0][0] == before
    assert osql("select count(*) from notifications where reference_type = 'ORDER' and reference_id = :o and recipient_user_id in (select id from users where role = 'SALESMAN')", o=o)[0][0] == 0
    assert osql("select count(*) from deliveries where order_id = :o", o=o)[0][0] == 0   # a reminder never creates a delivery assignment


def test_an_unconfirmed_order_gets_no_reminder(client, world, agency):
    stock_godown(client, world, 90)
    o = order(client, world, cases=1).json()                                         # still SUBMITTED
    osql("update orders set created_at = cast(:t as timestamptz) where id = :o", t=MON, o=o["id"])
    run(TUE_10)
    assert rem(o["id"]) == []


def test_repeats_every_interval_only_after_acknowledgement_and_only_staff_can_acknowledge(client, world, placed):
    o = placed["id"]
    run(TUE_10)
    assert run("2026-11-03 07:40:00+00") == 0 or rem(o) == [(1, "FIRST_DAY", "SENT")]          # nobody acknowledged: no repeat
    assert client.post(f"{API}/deliveries/order-reminders/{o}/acknowledge", headers=H(client, world, "salesman")).status_code == 403
    assert client.post(f"{API}/deliveries/order-reminders/{o}/acknowledge", headers=H(client, world, "cust_user1")).status_code in (401, 403)
    ack = client.post(f"{API}/deliveries/order-reminders/{o}/acknowledge", headers=H(client, world, "office"))
    assert ack.status_code == 200, ack.text
    assert client.post(f"{API}/deliveries/order-reminders/{o}/acknowledge", headers=H(client, world, "office")).status_code == 409      # nothing open any more
    osql("update order_reminders set acknowledged_at = cast(:t as timestamptz), sent_at = cast(:t as timestamptz) where order_id = :o", t=TUE_10, o=o)
    run("2026-11-03 06:00:00+00")                                                    # 1.5 h later
    assert [r[0] for r in rem(o)] == [1]
    run("2026-11-03 07:30:00+00")                                                    # 3 h later
    assert [r[0] for r in rem(o)] == [1, 2]
    run("2026-11-03 07:31:00+00")
    assert [r[0] for r in rem(o)] == [1, 2]                                          # not twice


def test_quiet_hours_non_working_days_and_the_agency_time_zone_apply(client, world, placed):
    o = placed["id"]
    run("2026-11-03 16:00:00+00"); run("2026-11-03 01:00:00+00"); run("2026-11-08 04:30:00+00")      # 21:30 IST, 06:30 IST, a Sunday
    assert rem(o) == []
    osql("update agency_profile set timezone = 'Asia/Tokyo'")                       # 04:30 UTC Tuesday = 13:30 in Tokyo: allowed
    run(TUE_10)
    assert rem(o) == [(1, "FIRST_DAY", "SENT")]


def test_the_notification_preference_is_honoured_but_the_reminder_is_still_recorded(client, world, placed):
    o = placed["id"]
    osql("insert into app_settings (setting_key, setting_value) values ('notifications.delivery_reminder', 'false'::jsonb) on conflict (setting_key) do update set setting_value = excluded.setting_value")
    run(TUE_10)
    assert rem(o) == [(1, "FIRST_DAY", "SENT")]
    assert osql("select count(*) from notifications where reference_type = 'ORDER' and reference_id = :o", o=o)[0][0] == 0


def test_two_overlapping_runs_create_one_reminder(client, world, placed):
    o = placed["id"]
    t = [threading.Thread(target=run, args=(TUE_10,)) for _ in range(4)]
    [x.start() for x in t]; [x.join() for x in t]
    assert rem(o) == [(1, "FIRST_DAY", "SENT")]


# ---- stop conditions ----------------------------------------------------------------------------------------------------------------------------------

def test_dispatching_the_order_stops_its_reminders_and_hands_them_to_the_delivery_with_the_same_clock(client, world, placed):
    o = placed["id"]
    run(TUE_10)
    inv = client.post(f"{API}/orders/{o}/invoice", headers=H(client, world, "office")).json()["invoice"]
    assert create(client, world, [inv["id"]], world.vehicle, key=key()).status_code == 201
    assert rem(o) == [(1, "FIRST_DAY", "STOPPED")]
    run("2026-11-04 04:30:00+00")
    assert rem(o) == [(1, "FIRST_DAY", "STOPPED")]                                  # an order on a dispatch is no longer an undispatched order
    did = osql("select id from deliveries where order_id = :o", o=o)[0][0]
    assert osql("select (pending_since at time zone 'Asia/Kolkata')::date = date '2026-11-02' from deliveries where id = :d", d=did)[0][0]   # the delivery's own reminders still count from the order date
    osql("update deliveries set pending_since = cast('2999-01-01' as timestamptz) where id <> :d and closed_at is null", d=did)
    osql("update deliveries set pending_since = cast(:t as timestamptz) where id = :d", t=MON, d=did)
    assert osql("select delivery_reminders_run(cast(:t as timestamptz))", t="2026-11-05 04:30:00+00")[0][0] == 1


def test_a_cancelled_order_stops_its_reminders(client, world, placed):
    o = placed["id"]
    run(TUE_10)
    c = client.post(f"{API}/orders/{o}/cancel", headers=H(client, world, "office"), json={"reason": "customer cancelled"})
    assert c.status_code == 200, c.text
    assert rem(o) == [(1, "FIRST_DAY", "STOPPED")]
    run("2026-11-04 04:30:00+00")
    assert rem(o) == [(1, "FIRST_DAY", "STOPPED")]


def test_the_sweep_stops_reminders_for_an_order_that_moved_on_even_if_no_trigger_fired(client, world, placed):
    o = placed["id"]
    run(TUE_10)
    osql("alter table orders disable trigger trg_order_reminders_stop_status")
    try:
        osql("update orders set status = 'DELIVERED' where id = :o", o=o)                  # owner-side change that bypasses the stop trigger
    except Exception:
        osql("alter table orders enable trigger trg_order_reminders_stop_status"); raise
    osql("alter table orders enable trigger trg_order_reminders_stop_status")
    run("2026-11-03 05:00:00+00")
    assert rem(o) == [(1, "FIRST_DAY", "STOPPED")]


# ---- access and the manual run -------------------------------------------------------------------------------------------------------------------------

def test_listing_and_manual_run_are_staff_only_and_report_both_kinds(client, world, placed):
    o = placed["id"]
    for who in ("salesman", "cust_user1"):
        assert client.get(f"{API}/deliveries/order-reminders", headers=H(client, world, who)).status_code in (401, 403)
    assert client.post(f"{API}/deliveries/reminders/run", headers=H(client, world, "office")).status_code == 200
    osql("update orders set created_at = cast(:t as timestamptz) where id = :o", t="2020-01-01 04:00:00+00", o=o)
    r = client.post(f"{API}/deliveries/reminders/run", headers=H(client, world, "admin")).json()
    assert set(r) >= {"created", "deliveries", "orders"}
    lst = client.get(f"{API}/deliveries/order-reminders", headers=H(client, world, "office"))
    assert lst.status_code == 200
    # the manual run only produces one if the real clock is a working day outside quiet hours; force one so the listing is exercised
    osql("insert into order_reminders (order_id, reminder_type, sequence, scheduled_at, sent_at, status) select :o, 'FIRST_DAY', 1, now(), now(), 'SENT' where not exists (select 1 from order_reminders where order_id = :o and status <> 'STOPPED')", o=o)
    items = client.get(f"{API}/deliveries/order-reminders", headers=H(client, world, "office")).json()["items"]
    assert any(i["orderId"] == o for i in items)


# ---- linked re-delivery after a closure ---------------------------------------------------------------------------------------------------------------

def _fail_thrice(client, world, did):
    for n in range(3):
        assert record(client, world, "salesman", did, "FAILED", f"try {n}").status_code == 201


def _close_review(client, world, did, note="customer unreachable"):
    r = client.post(f"{API}/deliveries/{did}/review", headers=H(client, world, "office"), json={"decision": "CLOSE", "note": note})
    assert r.status_code == 200, r.text


def _free_the_vehicle(client, world, two, other):
    """The other stop on the dispatch is delivered in full and the dispatch completed, so the vehicle can take a new dispatch."""
    assert record(client, world, "salesman", other, "DELIVERED").status_code == 201
    done = client.post(f"{API}/dispatches/{two['dispatch']['id']}/complete", headers=H(client, world, "admin"))
    assert done.status_code == 200, done.text


def test_a_new_dispatch_after_closure_creates_a_linked_new_delivery_and_leaves_the_old_one_untouched(client, world, two):
    old = two["dA"]
    _fail_thrice(client, world, old)
    _free_the_vehicle(client, world, two, two["dB"])
    _close_review(client, world, old)
    before = get(client, world, "office", old).json()
    assert before["closureKind"] == "CLOSED_UNDELIVERED"
    d = create(client, world, [two["A"]["id"]], world.vehicle, key=key())
    assert d.status_code == 201, d.text
    rows = osql("select id from deliveries where invoice_id = :i and id <> :o", i=two["A"]["id"], o=old)
    assert len(rows) == 1
    new = str(rows[0][0])
    n = get(client, world, "office", new).json()
    assert n["previousDeliveryId"] == old and n["previousDeliveryNumber"] == before["deliveryNumber"]
    assert n["status"] == "OUT_FOR_DELIVERY" and n["attemptsUsed"] == 0 and n["totalPieces"] == 24 and n["outstandingPieces"] == 24
    assert [e["event"] for e in n["events"]][:3] == ["CREATED", "ASSIGNED", "REDELIVERY_CREATED"]
    after = get(client, world, "office", old).json()
    assert after["closureKind"] == "CLOSED_UNDELIVERED" and after["closedAt"] == before["closedAt"] and after["attemptsUsed"] == 3 and after["nextDeliveryId"] == new
    assert after["status"] == before["status"] and after["attempts"] == before["attempts"] and len(after["events"]) == len(before["events"])
    assert osql("select count(*) from deliveries where invoice_id = :i and closed_at is null and status <> 'CANCELLED'", i=two["A"]["id"])[0][0] == 1
    assert record(client, world, "salesman", old, "DELIVERED").status_code == 409                    # the closed record still refuses attempts
    assert record(client, world, "salesman", new, "DELIVERED").status_code == 201                    # the new one works and starts a fresh attempt count
    assert get(client, world, "office", new).json()["status"] == "DELIVERED"


def test_a_part_delivered_open_delivery_goes_on_the_next_dispatch_for_what_is_left(client, world, two):
    old = two["dB"]
    item = get(client, world, "office", old).json()["items"][0]
    assert record(client, world, "salesman", old, "PARTIAL", "took some", [{"itemId": item["id"], "delivered": 10}]).status_code == 201
    _free_the_vehicle(client, world, two, two["dA"])
    d = create(client, world, [two["B"]["id"]], world.vehicle, key=key())
    assert d.status_code == 201, d.text                                              # before this audit the remainder could never be dispatched again
    assert osql("select count(*) from deliveries where invoice_id = :i", i=two["B"]["id"])[0][0] == 1          # the same open delivery, not a second one
    n = get(client, world, "office", old).json()
    assert n["status"] == "OUT_FOR_DELIVERY" and n["attemptsUsed"] == 1 and n["deliveredPieces"] == 10 and n["outstandingPieces"] == item["quantityPieces"] - 10


def test_a_new_delivery_after_closure_carries_only_what_was_not_delivered_before(client, world, two):
    old = two["dB"]
    item = get(client, world, "office", old).json()["items"][0]
    assert record(client, world, "salesman", old, "PARTIAL", "took some", [{"itemId": item["id"], "delivered": 10}]).status_code == 201
    for n in range(2):
        assert record(client, world, "salesman", old, "FAILED", f"again {n}").status_code == 201
    _free_the_vehicle(client, world, two, two["dA"])
    _close_review(client, world, old, "rest not wanted")
    c = get(client, world, "office", old).json()
    assert c["closureKind"] == "CLOSED_UNDELIVERED" and c["deliveredPieces"] == 10 and c["closedUndeliveredPieces"] == item["quantityPieces"] - 10
    d = create(client, world, [two["B"]["id"]], world.vehicle, key=key())
    assert d.status_code == 201, d.text
    new = str(osql("select id from deliveries where invoice_id = :i and id <> :o", i=two["B"]["id"], o=old)[0][0])
    n = get(client, world, "office", new).json()
    assert n["previousDeliveryId"] == old and n["totalPieces"] == item["quantityPieces"] - 10 and n["deliveredPieces"] == 0
    assert record(client, world, "salesman", new, "DELIVERED").status_code == 201
    assert osql("select coalesce(sum(delivered_quantity_pieces), 0) from delivery_items di join deliveries d on d.id = di.delivery_id where d.invoice_id = :i", i=two["B"]["id"])[0][0] == item["quantityPieces"]   # exactly the invoice quantity, never more
    assert get(client, world, "office", old).json()["deliveredPieces"] == 10                  # the old record is unchanged


def test_a_fully_delivered_invoice_cannot_get_a_second_delivery(client, world, two):
    assert record(client, world, "salesman", two["dA"], "DELIVERED").status_code == 201
    _free_the_vehicle(client, world, two, two["dB"])
    d = create(client, world, [two["A"]["id"]], world.vehicle, key=key())
    assert d.status_code == 409 and d.json()["code"] in ("INVOICE_NOT_ELIGIBLE", "INVOICE_ALREADY_DISPATCHED"), d.text
    assert osql("select count(*) from deliveries where invoice_id = :i", i=two["A"]["id"])[0][0] == 1


def test_the_database_itself_refuses_a_second_delivery_when_everything_was_delivered(client, world, two):
    """Defence in depth below the dispatch API: delivery_assign refuses an invoice whose lines are all delivered, and a cancelled one."""
    assert record(client, world, "salesman", two["dA"], "DELIVERED").status_code == 201
    stop = osql("select id from route_dispatch_invoices where invoice_id = :i", i=two["A"]["id"])[0][0]
    osql("update deliveries set dispatch_invoice_id = null where id = :d", d=two["dA"])                     # throw-away database: simulate a stop left pointing nowhere
    with pytest.raises(Exception, match="already been delivered"):
        with owner_ctx_conn(user_id=world.admin, role="ADMIN") as c:
            sqlrun(c, "select delivery_assign(:s)", s=str(stop))


def test_a_cancelled_invoice_gets_no_new_delivery_after_a_closure(client, world, two):
    old = two["dA"]
    _fail_thrice(client, world, old)
    _free_the_vehicle(client, world, two, two["dB"])
    _close_review(client, world, old)
    assert client.post(f"{API}/invoices/{two['A']['id']}/cancel", headers=H(client, world, "admin"), json={"reason": "wrong bill"}).status_code in (200, 201)
    d = create(client, world, [two["A"]["id"]], world.vehicle, key=key())
    assert d.status_code == 409 and d.json()["code"] == "INVOICE_NOT_ELIGIBLE", d.text
    assert osql("select count(*) from deliveries where invoice_id = :i", i=two["A"]["id"])[0][0] == 1


# ---- cancelled deliveries: the order and the delivery state decide, not merely "no active delivery" -----------------------------------------------------

def _invoice_and_dispatch(client, world, o):
    inv = client.post(f"{API}/orders/{o}/invoice", headers=H(client, world, "office")).json()["invoice"]
    d = create(client, world, [inv["id"]], world.vehicle, key=key())
    assert d.status_code == 201, d.text
    return inv, d.json()


def test_a_dispatch_cancelled_before_any_attempt_puts_the_order_back_on_the_reminders(client, world, placed):
    """The goods are still owed and nobody is delivering them: the order is undispatched again, so the day-after clock (from the order date) reminds the office."""
    o = placed["id"]
    _, d = _invoice_and_dispatch(client, world, o)
    assert client.post(f"{API}/dispatches/{d['id']}/cancel", headers=H(client, world, "admin"), json={"reason": "vehicle broke down"}).status_code == 200
    assert osql("select status from deliveries where order_id = :o", o=o)[0][0] == "CANCELLED"
    run(TUE_10)
    assert rem(o) == [(1, "FIRST_DAY", "SENT")]


def test_an_order_whose_invoice_was_cancelled_gets_no_dispatch_reminder_with_or_without_a_delivery(client, world, placed):
    """Nothing is dispatchable once the only bill is cancelled; the office has to re-bill or cancel the order, so a dispatch reminder would mislead."""
    o = placed["id"]
    inv = client.post(f"{API}/orders/{o}/invoice", headers=H(client, world, "office")).json()["invoice"]
    assert client.post(f"{API}/invoices/{inv['id']}/cancel", headers=H(client, world, "admin"), json={"reason": "wrong bill"}).status_code in (200, 201)
    run(TUE_10)
    assert rem(o) == []


def test_a_delivery_cancelled_because_its_invoice_was_cancelled_does_not_restart_reminders(client, world, placed):
    o = placed["id"]
    inv, _ = _invoice_and_dispatch(client, world, o)
    assert client.post(f"{API}/invoices/{inv['id']}/cancel", headers=H(client, world, "admin"), json={"reason": "wrong bill"}).status_code in (200, 201)
    assert osql("select status from deliveries where order_id = :o", o=o)[0][0] == "CANCELLED"
    run(TUE_10); run("2026-11-04 04:30:00+00")
    assert rem(o) == []

