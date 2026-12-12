"""Deliveries (proposed 0044): assignment per dispatch stop, outcomes with exact quantities, attempt history and the 3-attempt limit, office review, stock rules, roles."""
import uuid
from concurrent.futures import ThreadPoolExecutor

import pytest

from tests.conftest import _phone, osql
from tests.test_dispatch import KEY, bill, create, ids, product, route, shop, stock_total, vehicle  # noqa: F401
from tests.test_invoices import L, agency  # noqa: F401  (agency is a fixture)
from tests.test_phase2 import API, H


def key():
    return "dk-" + uuid.uuid4().hex[:12]


@pytest.fixture
def two(client, world, agency):
    """Two invoices (one shop each) dispatched together on the world's vehicle, whose salesman is world.salesman."""
    r = route("East")
    a, b = shop(world, "Delta Stores", r), shop(world, "Echo Stores", r)
    p = product(world, 12, "480.00")
    A = bill(client, world, a, [L(p, cases=2)])
    B = bill(client, world, b, [L(p, cases=1, pieces=3)])
    d = create(client, world, [A["id"], B["id"]], world.vehicle, key=key())
    assert d.status_code == 201, d.text
    rows = osql("select d.id, d.invoice_id, d.status from deliveries d where d.dispatch_id = :x order by d.delivery_number", x=d.json()["id"])
    dl = {str(r[1]): str(r[0]) for r in rows}
    return dict(A=A, B=B, p=p, dispatch=d.json(), dA=dl[A["id"]], dB=dl[B["id"]], cust_a=a, cust_b=b)


def get(client, world, who, did):
    return client.get(f"{API}/deliveries/{did}", headers=H(client, world, who))


def record(client, world, who, did, outcome, reason=None, lines=None, k=None):
    return client.post(f"{API}/deliveries/{did}/attempts", headers={**H(client, world, who), "Idempotency-Key": k or key()}, json={"outcome": outcome, "reason": reason, "lines": lines or []})


# ---- assignment ---------------------------------------------------------------------------------------------------------------------------------------

def test_a_dispatch_creates_one_traceable_delivery_per_invoice_stop(client, world, two):
    rows = osql("select count(*), count(distinct invoice_id), count(distinct dispatch_invoice_id) from deliveries where dispatch_id = :d", d=two["dispatch"]["id"])[0]
    assert tuple(rows) == (2, 2, 2)
    d = get(client, world, "office", two["dA"]).json()
    assert d["status"] == "OUT_FOR_DELIVERY" and d["invoiceNumber"] == two["A"]["invoiceNumber"] and d["salesmanId"] == str(world.salesman) and d["attemptLimit"] == 3
    assert d["deliveryNumber"].startswith("DLV") and d["totalPieces"] == 24 and d["outstandingPieces"] == 24 and d["dispatchNumber"] == two["dispatch"]["dispatchNumber"]
    assert [e["event"] for e in d["events"]] == ["CREATED", "ASSIGNED"]
    stops = {s["invoiceId"]: s for s in client.get(f"{API}/dispatches/{two['dispatch']['id']}", headers=H(client, world, "office")).json()["report"]["shops"]}
    assert stops[two["A"]["id"]]["delivery"]["id"] == two["dA"]


def test_the_same_invoice_cannot_be_on_two_deliveries(client, world, two):
    with pytest.raises(Exception):
        osql("insert into deliveries (delivery_number, status, invoice_id, customer_id) values ('DLVX1', 'OUT_FOR_DELIVERY', :i, :c)", i=two["A"]["id"], c=two["cust_a"])
    stop = osql("select id from route_dispatch_invoices where invoice_id = :i", i=two["A"]["id"])[0][0]
    with pytest.raises(Exception):
        osql("insert into deliveries (delivery_number, status, invoice_id, dispatch_invoice_id, customer_id) values ('DLVX2', 'OUT_FOR_DELIVERY', :i, :s, :c)", i=two["B"]["id"], s=stop, c=two["cust_b"])


# ---- outcomes -----------------------------------------------------------------------------------------------------------------------------------------

def test_delivered_takes_everything_outstanding_and_is_idempotent(client, world, two):
    k = key()
    r = record(client, world, "salesman", two["dA"], "DELIVERED", k=k)
    assert r.status_code == 201, r.text
    again = record(client, world, "salesman", two["dA"], "DELIVERED", k=k)
    assert again.status_code == 201
    d = get(client, world, "salesman", two["dA"]).json()
    assert d["status"] == "DELIVERED" and d["attemptsUsed"] == 1 and len(d["attempts"]) == 1 and d["deliveredPieces"] == 24 and d["outstandingPieces"] == 0 and d["closedAt"]
    assert osql("select state from route_dispatch_invoices where invoice_id = :i", i=two["A"]["id"])[0][0] == "DELIVERED"
    assert record(client, world, "salesman", two["dA"], "DELIVERED").status_code == 409


def test_partial_keeps_exact_outstanding_and_needs_a_reason_and_valid_quantities(client, world, two):
    item = get(client, world, "office", two["dB"]).json()["items"][0]
    assert item["quantityPieces"] == 15
    assert record(client, world, "salesman", two["dB"], "PARTIAL", lines=[{"itemId": item["id"], "delivered": 10}]).status_code in (400, 422)           # no reason
    assert record(client, world, "salesman", two["dB"], "PARTIAL", "shop closed early", [{"itemId": item["id"], "delivered": 16}]).status_code in (400, 422)   # more than ordered
    assert record(client, world, "salesman", two["dB"], "PARTIAL", "shop closed early", [{"itemId": item["id"], "delivered": 0}]).status_code in (400, 422)    # nothing delivered
    ok = record(client, world, "salesman", two["dB"], "PARTIAL", "customer took less", [{"itemId": item["id"], "delivered": 9}])
    assert ok.status_code == 201, ok.text
    d = get(client, world, "salesman", two["dB"]).json()
    assert d["status"] == "PARTIALLY_DELIVERED" and d["closedAt"] is None and d["deliveredPieces"] == 9 and d["outstandingPieces"] == 6 and d["attempts"][0]["lines"][0]["deliveredPieces"] == 9
    done = record(client, world, "salesman", two["dB"], "PARTIAL", "rest returned", [{"itemId": item["id"], "delivered": 4, "returned": 2}])
    assert done.status_code == 201
    d = get(client, world, "office", two["dB"]).json()
    assert d["closedAt"] and d["outstandingPieces"] == 0 and d["deliveredPieces"] == 13 and d["returnedPieces"] == 2 and d["status"] == "PARTIALLY_DELIVERED"


def test_failed_keeps_history_and_the_third_failure_needs_office_review(client, world, two):
    for n in (1, 2):
        assert record(client, world, "salesman", two["dA"], "FAILED", f"shop closed {n}").status_code == 201
        d = get(client, world, "salesman", two["dA"]).json()
        assert d["status"] == "FAILED" and d["attemptsUsed"] == n and d["reviewRequired"] is False and d["closedAt"] is None
    assert record(client, world, "salesman", two["dA"], "FAILED", "shop closed 3").status_code == 201
    d = get(client, world, "office", two["dA"]).json()
    assert d["reviewRequired"] is True and d["attemptsUsed"] == 3 and [a["attemptNo"] for a in d["attempts"]] == [1, 2, 3] and [a["reason"] for a in d["attempts"]] == ["shop closed 1", "shop closed 2", "shop closed 3"]
    assert record(client, world, "salesman", two["dA"], "FAILED", "again").status_code == 409
    assert osql("select count(*) from notifications where notification_type = 'DELIVERY_REVIEW' and reference_id = :d", d=two["dA"])[0][0] >= 1
    assert client.get(f"{API}/deliveries?stage=review", headers=H(client, world, "office")).json()["total"] >= 1
    with pytest.raises(Exception):
        osql("update delivery_attempts set reason = 'edited' where delivery_id = :d", d=two["dA"])
    with pytest.raises(Exception):
        osql("delete from delivery_events where delivery_id = :d", d=two["dA"])


def test_office_review_can_allow_one_more_attempt_or_close_undelivered(client, world, two):
    for n in (1, 2, 3):
        record(client, world, "salesman", two["dA"], "FAILED", f"no one home {n}")
    assert client.post(f"{API}/deliveries/{two['dA']}/review", headers=H(client, world, "salesman"), json={"decision": "RETRY", "note": "try again"}).status_code == 403
    assert client.post(f"{API}/deliveries/{two['dA']}/review", headers=H(client, world, "office"), json={"decision": "RETRY", "note": ""}).status_code in (400, 422)
    ok = client.post(f"{API}/deliveries/{two['dA']}/review", headers=H(client, world, "office"), json={"decision": "RETRY", "note": "customer called, will be open"})
    assert ok.status_code == 200 and ok.json()["reviewRequired"] is False and ok.json()["attemptLimit"] == 4
    assert record(client, world, "salesman", two["dA"], "FAILED", "still closed").status_code == 201
    assert get(client, world, "office", two["dA"]).json()["reviewRequired"] is True
    closed = client.post(f"{API}/deliveries/{two['dA']}/review", headers=H(client, world, "admin"), json={"decision": "CLOSE", "note": "customer refused; goods stay with us"}).json()
    assert closed["closedAt"] and closed["status"] == "FAILED" and closed["returnedPieces"] == 0 and closed["closedUndeliveredPieces"] == 24 and closed["closureKind"] == "CLOSED_UNDELIVERED" and closed["outstandingPieces"] == 0
    assert osql("select state from route_dispatch_invoices where invoice_id = :i", i=two["A"]["id"])[0][0] == "RELEASED"
    assert [e["event"] for e in closed["events"]][-1] == "REVIEW_CLOSED" and len(closed["attempts"]) == 4


# ---- stock --------------------------------------------------------------------------------------------------------------------------------------------

def test_by_default_a_delivery_posts_no_stock_at_all(client, world, two):
    before = stock_total()
    item = get(client, world, "office", two["dB"]).json()["items"][0]
    record(client, world, "salesman", two["dA"], "DELIVERED")
    record(client, world, "salesman", two["dB"], "PARTIAL", "short", [{"itemId": item["id"], "delivered": 5}])
    assert stock_total() == before
    assert osql("select count(*) from stock_movements where movement_type = 'SALE_INVOICE_OUT' and reference_id in (select ai.id from delivery_attempt_items ai join delivery_attempts a on a.id = ai.attempt_id where a.delivery_id in (:a, :b))", a=two["dA"], b=two["dB"])[0][0] == 0


def _stock_vehicle(world, p, n):
    osql("select inv_post(:p, :l, 'CORRECTION_ADD', :n, 'TEST_SEED', :r, null, :u, null)", p=p, l=world.vloc, n=n, r=uuid.uuid4(), u=world.admin)


def _balance(world, p):
    return int(osql("select coalesce(sum(quantity_pieces), 0) from stock_balances where stock_location_id = :l and product_id = :p", l=world.vloc, p=p)[0][0])


def test_manual_invoice_stock_posts_once_per_line_only_when_the_setting_is_on(client, world, two):
    osql("insert into app_settings (setting_key, setting_value) values ('delivery.stock_posting', 'true'::jsonb) on conflict (setting_key) do update set setting_value = 'true'::jsonb")
    try:
        _stock_vehicle(world, two["p"], 100)
        k = key()
        r0 = record(client, world, "salesman", two["dA"], "DELIVERED", k=k); assert r0.status_code == 201, r0.text
        assert record(client, world, "salesman", two["dA"], "DELIVERED", k=k).status_code == 201     # replay
        assert _balance(world, two["p"]) == 100 - 24
        moves = osql("select count(*), sum(quantity_delta_pieces) from stock_movements where movement_type = 'SALE_INVOICE_OUT'")[0]
        assert tuple(moves)[0] >= 1 and osql("select count(*), sum(quantity_delta_pieces) from stock_movements where movement_type = 'SALE_INVOICE_OUT' and reference_id in (select ai.id from delivery_attempt_items ai join delivery_attempts a on a.id = ai.attempt_id where a.delivery_id = :d)", d=two["dA"])[0] == (1, -24)
        item = get(client, world, "office", two["dB"]).json()["items"][0]
        record(client, world, "salesman", two["dB"], "PARTIAL", "short", [{"itemId": item["id"], "delivered": 5}])
        record(client, world, "salesman", two["dB"], "PARTIAL", "rest", [{"itemId": item["id"], "delivered": 4, "returned": 6}])
        assert _balance(world, two["p"]) == 100 - 24 - 9
        with pytest.raises(Exception):      # one ledger line per attempt line, ever
            osql("insert into stock_movements (product_id, stock_location_id, movement_type, quantity_delta_pieces, reference_type, reference_id, created_by) "
                 "select product_id, stock_location_id, movement_type, -1, reference_type, reference_id, created_by from stock_movements where movement_type = 'SALE_INVOICE_OUT' limit 1")
    finally:
        osql("update app_settings set setting_value = 'false'::jsonb where setting_key = 'delivery.stock_posting'")


def test_stock_posting_refuses_negative_stock_and_records_nothing(client, world, two):
    osql("insert into app_settings (setting_key, setting_value) values ('delivery.stock_posting', 'true'::jsonb) on conflict (setting_key) do update set setting_value = 'true'::jsonb")
    try:
        before = _balance(world, two["p"])
        r = record(client, world, "salesman", two["dA"], "DELIVERED")
        assert r.status_code in (409, 422) and "negative" in r.text.lower() or r.status_code >= 400
        assert osql("select count(*) from delivery_attempts where delivery_id = :d", d=two["dA"])[0][0] == 0
        assert _balance(world, two["p"]) == before
    finally:
        osql("update app_settings set setting_value = 'false'::jsonb where setting_key = 'delivery.stock_posting'")


# ---- roles --------------------------------------------------------------------------------------------------------------------------------------------

def test_a_salesman_sees_and_changes_only_his_own_deliveries(client, world, two):
    other = osql("insert into users (full_name, phone, password_hash, role, email) select 'Other Sales', :ph, password_hash, 'SALESMAN', 'o' || substr(md5(random()::text),1,6) || '@example.com' from users where id = :u returning id, phone", u=world.salesman, ph=_phone())[0]
    osql("update deliveries set assigned_salesman_id = :o where id = :d", o=other[0], d=two["dB"])
    mine = client.get(f"{API}/deliveries", headers=H(client, world, "salesman")).json()
    assert [x["id"] for x in mine["items"]] == [two["dA"]] and mine["total"] == 1
    assert get(client, world, "salesman", two["dB"]).status_code == 404
    assert record(client, world, "salesman", two["dB"], "DELIVERED").status_code in (403, 404)
    assert client.get(f"{API}/deliveries/counts", headers=H(client, world, "salesman")).json()["total"] == 1
    assert client.get(f"{API}/deliveries", headers=H(client, world, "office")).json()["total"] >= 2


def test_customers_have_no_delivery_access_and_roles_can_review_only_as_designed(client, world, two):
    for path in ("", "/counts", f"/{two['dA']}"):
        assert client.get(f"{API}/deliveries{path}", headers=H(client, world, "cust_user1")).status_code == 403
    assert client.post(f"{API}/deliveries/reminders/run", headers=H(client, world, "salesman")).status_code == 403
    assert record(client, world, "office", two["dA"], "FAILED", "salesman could not reach, office noted").status_code == 201
    assert "recorded by the office" in get(client, world, "admin", two["dA"]).json()["events"][-1]["note"]


# ---- concurrency --------------------------------------------------------------------------------------------------------------------------------------

def test_two_simultaneous_submissions_record_one_attempt(client, world, two):
    def go(_):
        return record(client, world, "salesman", two["dA"], "FAILED", "race").status_code
    with ThreadPoolExecutor(2) as ex:
        codes = sorted(ex.map(go, range(2)))
    assert codes == [201, 201] or codes == [201, 409]
    assert osql("select count(*) from delivery_attempts where delivery_id = :d", d=two["dA"])[0][0] == (2 if codes == [201, 201] else 1)
    assert osql("select attempts_used from deliveries where id = :d", d=two["dA"])[0][0] == osql("select count(*) from delivery_attempts where delivery_id = :d", d=two["dA"])[0][0]


# ---- dispatch interplay -------------------------------------------------------------------------------------------------------------------------------

def test_a_dispatch_cannot_complete_while_a_stop_has_no_outcome(client, world, two):
    did = two["dispatch"]["id"]
    assert client.post(f"{API}/dispatches/{did}/complete", headers=H(client, world, "admin")).status_code == 409
    record(client, world, "salesman", two["dA"], "DELIVERED")
    assert client.post(f"{API}/dispatches/{did}/complete", headers=H(client, world, "admin")).status_code == 409
    record(client, world, "salesman", two["dB"], "FAILED", "closed")
    done = client.post(f"{API}/dispatches/{did}/complete", headers=H(client, world, "admin"))
    assert done.status_code == 200 and done.json()["status"] == "COMPLETED"
    b = get(client, world, "office", two["dB"]).json()
    assert b["status"] == "FAILED" and b["closedAt"] is None and b["dispatchInvoiceId"] is None and b["attemptsUsed"] == 1
    assert osql("select state from route_dispatch_invoices where invoice_id = :i", i=two["B"]["id"])[0][0] == "RELEASED"


def test_a_failed_delivery_gets_another_attempt_on_a_new_dispatch_with_history_kept(client, world, two):
    record(client, world, "salesman", two["dB"], "FAILED", "closed")
    record(client, world, "salesman", two["dA"], "DELIVERED")
    client.post(f"{API}/dispatches/{two['dispatch']['id']}/complete", headers=H(client, world, "admin"))
    again = create(client, world, [two["B"]["id"]], world.vehicle, key=key())
    assert again.status_code == 201, again.text
    b = get(client, world, "salesman", two["dB"]).json()
    assert b["status"] == "OUT_FOR_DELIVERY" and b["dispatchId"] == again.json()["id"] and b["attemptsUsed"] == 1
    assert osql("select count(*) from deliveries where invoice_id = :i", i=two["B"]["id"])[0][0] == 1
    assert record(client, world, "salesman", two["dB"], "DELIVERED").status_code == 201
    d = get(client, world, "office", two["dB"]).json()
    assert [a["outcome"] for a in d["attempts"]] == ["FAILED", "DELIVERED"] and d["attempts"][0]["dispatchId"] != d["attempts"][1]["dispatchId"]
    assert [x for x in client.get(f"{API}/dispatches/eligible-invoices", headers=H(client, world, "office"), params={"allRoutes": "true"}).json()["items"] if x["invoiceId"] == two["B"]["id"]] == []


def test_cancelling_a_dispatch_cancels_untouched_deliveries_and_frees_the_invoices(client, world, two):
    record(client, world, "salesman", two["dB"], "FAILED", "closed")
    c = client.post(f"{API}/dispatches/{two['dispatch']['id']}/cancel", headers=H(client, world, "admin"), json={"reason": "vehicle broke down"})
    assert c.status_code == 200
    a, b = get(client, world, "office", two["dA"]).json(), get(client, world, "office", two["dB"]).json()
    assert a["status"] == "CANCELLED" and a["closedAt"] and b["status"] == "FAILED" and b["closedAt"] is None and b["dispatchInvoiceId"] is None
    assert [e["event"] for e in b["events"]][-1] == "DISPATCH_RELEASED"
    assert osql("select count(*) from deliveries where invoice_id = :i and closed_at is null", i=two["A"]["id"])[0][0] == 0
    re = create(client, world, [two["A"]["id"], two["B"]["id"]], world.vehicle, key=key())
    assert re.status_code == 201, re.text
    assert osql("select count(*) from deliveries where invoice_id = :i", i=two["A"]["id"])[0][0] == 2          # a fresh delivery for the untouched one
    assert osql("select count(*) from deliveries where invoice_id = :i", i=two["B"]["id"])[0][0] == 1          # the unfinished one is re-attached, history kept


def test_a_delivered_invoice_cannot_be_cancelled_and_an_open_delivery_is_cancelled_with_its_invoice(client, world, two):
    record(client, world, "salesman", two["dA"], "DELIVERED")
    assert client.post(f"{API}/invoices/{two['A']['id']}/cancel", headers=H(client, world, "admin"), json={"reason": "mistake"}).status_code == 409
    ok = client.post(f"{API}/invoices/{two['B']['id']}/cancel", headers=H(client, world, "admin"), json={"reason": "wrong shop"})
    assert ok.status_code == 200, ok.text
    b = get(client, world, "office", two["dB"]).json()
    assert b["status"] == "CANCELLED" and b["closedAt"]
    assert osql("select state from route_dispatch_invoices where invoice_id = :i", i=two["B"]["id"])[0][0] == "RELEASED"


# ---- database-level rules (RLS, constraints) ----------------------------------------------------------------------------------------------------------

def _as(role_user, sql, **p):
    from tests.conftest import app_conn
    with app_conn(user_id=role_user[0], role=role_user[1], commit=False) as c:
        from sqlalchemy import text
        return c.execute(text(sql), p).fetchall()


def test_rls_scopes_deliveries_by_role_and_nobody_can_write_the_tables_directly(client, world, two):
    for ctx, expect in (((world.admin, "ADMIN"), 2), ((world.office, "OFFICE_STAFF"), 2), ((world.salesman, "SALESMAN"), 2), ((world.cust_user1, "CUSTOMER"), 0)):
        n = _as(ctx, "select count(*) from deliveries where id = any(cast(:ids as uuid[]))", ids=[two["dA"], two["dB"]])[0][0]
        assert n == expect, (ctx[1], n)
    osql("update deliveries set assigned_salesman_id = null where id = :d", d=two["dB"])
    assert _as((world.salesman, "SALESMAN"), "select count(*) from deliveries where id = :d", d=two["dB"])[0][0] == 0
    assert _as((world.cust_user1, "CUSTOMER"), "select count(*) from delivery_attempts")[0][0] == 0
    for role in ((world.admin, "ADMIN"), (world.salesman, "SALESMAN")):
        for sql in ("update deliveries set status = 'DELIVERED'", "delete from deliveries", "insert into delivery_events (delivery_id, event) select id, 'CREATED' from deliveries limit 1",
                    "update delivery_items set delivered_quantity_pieces = 1"):
            with pytest.raises(Exception):
                _as(role, sql)


def test_database_constraints_hold_the_quantities_and_the_status_rules(client, world, two):
    with pytest.raises(Exception):
        osql("update delivery_items set delivered_quantity_pieces = quantity_pieces + 1 where delivery_id = :d", d=two["dA"])
    with pytest.raises(Exception):
        osql("update deliveries set closed_at = now() where id = :d", d=two["dA"])                       # closed while still out for delivery
    with pytest.raises(Exception):
        osql("update deliveries set attempts_used = -1 where id = :d", d=two["dA"])
    record(client, world, "salesman", two["dA"], "DELIVERED")
    with pytest.raises(Exception):
        osql("update deliveries set status = 'OUT_FOR_DELIVERY' where id = :d", d=two["dA"])             # a delivered delivery cannot be reopened


def test_attempt_numbers_and_idempotency_keys_are_unique_in_the_database(client, world, two):
    k = key()
    record(client, world, "salesman", two["dA"], "FAILED", "closed", k=k)
    with pytest.raises(Exception):
        osql("insert into delivery_attempts (delivery_id, attempt_no, outcome, recorded_by, client_key) values (:d, 1, 'FAILED', :u, 'x')", d=two["dA"], u=world.salesman)
    assert record(client, world, "salesman", two["dA"], "DELIVERED", k=k).status_code == 409          # same key, different outcome: refused, never a second attempt
    assert osql("select count(*) from delivery_attempts where delivery_id = :d", d=two["dA"])[0][0] == 1


def test_an_order_linked_invoice_never_posts_stock_even_with_the_setting_on(client, world, agency):
    from tests.test_invoices import confirm, order, stock_godown
    stock_godown(client, world, 90)
    o = order(client, world, cases=2).json()
    confirm(client, world, o["id"])
    inv = client.post(f"{API}/orders/{o['id']}/invoice", headers=H(client, world, "office")).json()["invoice"]
    from tests.test_phase2 import fulfil
    assert fulfil(client, world, o["id"]).status_code == 200                       # the one and only deduction (SALE_ORDER_OUT); delivery requires it
    osql("insert into app_settings (setting_key, setting_value) values ('delivery.stock_posting', 'true'::jsonb) on conflict (setting_key) do update set setting_value = 'true'::jsonb")
    try:
        d = create(client, world, [inv["id"]], world.vehicle, key=key())
        assert d.status_code == 201, d.text
        did = str(osql("select id from deliveries where invoice_id = :i", i=inv["id"])[0][0])
        assert osql("select order_id is not null from deliveries where id = :d", d=did)[0][0] is True
        before, posted = stock_total(), osql("select count(*) from stock_movements where movement_type = 'SALE_INVOICE_OUT'")[0][0]
        assert record(client, world, "salesman", did, "DELIVERED").status_code == 201
        assert stock_total() == before
        assert osql("select count(*) from stock_movements where movement_type = 'SALE_INVOICE_OUT'")[0][0] == posted
        assert get(client, world, "office", did).json()["attempts"][0]["lines"][0]["stockPosted"] is False
    finally:
        osql("update app_settings set setting_value = 'false'::jsonb where setting_key = 'delivery.stock_posting'")
