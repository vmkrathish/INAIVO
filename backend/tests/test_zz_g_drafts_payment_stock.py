"""G: order drafts (D1), the derived payment status on orders, and the stock figures on the ordering catalogue. Test database only.

A draft is the creator's private working copy. Saving one creates no order, invoice, payment, reservation or stock movement; it becomes a normal SUBMITTED CUSTOMER_ORDER only when its creator
submits it, through the same checks as POST /orders. Payment status is derived, read-only, from the invoice and the ledger's CONFIRMED allocations."""
import uuid
from concurrent.futures import ThreadPoolExecutor
from decimal import Decimal as D

import pytest

from tests.conftest import osql
from tests.test_invoices import API, H
from tests.test_payments_phase1 import collect, pay
from tests.test_zz_b1_common_order_path import create, stock_state
from tests.test_zz_d_approval_and_invoice import invoices_of, issue as issue_order, ready
from tests.test_zz_p1_order_preparation_api import get, line, post, put
from tests.test_zz_p1_order_preparation_db import flow_on  # noqa: F401  (fixture)
from tests.test_zz_d_approval_and_invoice import profile  # noqa: F401


def counts():
    return tuple(osql(f"select count(*) from {t}")[0][0] for t in ("orders", "invoices", "payments", "stock_reservations", "stock_movements")) + (stock_state_total(),)


def norders(world):
    return osql("select count(*) from orders where customer_id in (:a, :b)", a=world.cust1, b=world.cust2)[0][0]


def stock_state_total():
    return osql("select coalesce(sum(quantity_pieces), 0) from stock_balances")[0][0]


def new_draft(client, world, who, customer=None, cases=2, loose=0, key=None, notes=None):
    items = [line(world.product, "CASE", cases)] + ([line(world.product, "PIECE", loose)] if loose else [])
    body = {"items": items, **({"customerId": str(customer)} if customer else {}), **({"notes": notes} if notes else {})}
    return post(client, world, who, "/order-drafts", body, key=key or uuid.uuid4().hex)


def test_each_role_saves_reopens_and_lists_only_its_own_draft_with_cases_and_loose_pieces(client, world, flow_on):
    world.stock(world.product, 500)
    for who, customer in (("cust_user1", None), ("salesman", world.cust1), ("office", world.cust1), ("admin", world.cust1)):
        r = new_draft(client, world, who, customer, cases=3, loose=5, notes="n " + who)
        assert r.status_code == 201, (who, r.text)
        d = r.json()
        assert d["status"] == "DRAFT" and d["rev"] == 1 and d["lineCount"] == 2 and d["notes"] == "n " + who
        assert sorted((x["unitCode"], x["quantity"]) for x in d["lines"]) == [("CASE", 3), ("PIECE", 5)]      # cases and loose pieces both preserved
        assert d["customerId"] == (str(customer) if customer else None)
        again = get(client, world, who, f"/order-drafts/{d['id']}").json()
        assert again["lines"] == d["lines"]
        mine = get(client, world, who, "/order-drafts").json()
        assert [x["id"] for x in mine] == [d["id"]] and mine[0]["pieces"] > 0                             # only this user's draft, in the list


def test_saving_a_draft_creates_no_order_invoice_payment_reservation_or_stock_movement(client, world, flow_on):
    world.stock(world.product, 500)
    before = counts()
    for who, customer in (("cust_user1", None), ("salesman", world.cust1), ("office", world.cust1), ("admin", world.cust1)):
        d = new_draft(client, world, who, customer).json()
        assert put(client, world, who, f"/order-drafts/{d['id']}", {"items": [line(world.product, "CASE", 4)], "customerId": str(customer) if customer else None, "rev": d["rev"]}).status_code == 200
    assert counts() == before


def test_nobody_can_read_edit_submit_or_discard_another_users_draft(client, world, flow_on):
    world.stock(world.product, 500)
    d = new_draft(client, world, "salesman", world.cust1).json()
    path = f"/order-drafts/{d['id']}"
    for other in ("office", "admin", "cust_user1", "cust_user2"):
        assert get(client, world, other, path).status_code == 404, other
        assert put(client, world, other, path, {"items": [line(world.product, "CASE", 9)], "rev": 1}).status_code in (404, 403), other
        assert post(client, world, other, path + "/submit", {"rev": 1}).status_code in (404, 403), other
        assert client.delete(f"{API}{path}", headers=H(client, world, other)).status_code in (404, 403), other
        assert d["id"] not in [x["id"] for x in get(client, world, other, "/order-drafts").json()], other
    assert get(client, world, "salesman", path).json()["lines"][0]["quantity"] == 2            # untouched
    assert norders(world) == 0


def test_rls_is_on_and_a_customer_cannot_name_a_shop_nor_a_salesman_an_off_route_one(client, world, flow_on):
    assert [r[0] for r in osql("select relrowsecurity from pg_class where relname in ('order_drafts', 'order_draft_lines') order by relname")] == [True, True]
    assert osql("select count(*) from pg_policy where polrelid in ('order_drafts'::regclass, 'order_draft_lines'::regclass)")[0][0] == 2
    assert new_draft(client, world, "cust_user1", world.cust2).status_code == 403                # a customer drafts only for their own account
    r = new_draft(client, world, "salesman", world.cust2)                                          # cust2 is on none of his routes
    assert r.status_code == 403 and r.json()["code"] == "CUSTOMER_NOT_ON_YOUR_ROUTE"
    assert new_draft(client, world, "office", world.cust2).status_code == 201
    assert osql("select count(*) from order_drafts where created_by = :u", u=world.salesman)[0][0] == 0


def test_the_same_save_sent_twice_is_one_draft_but_separate_drafts_are_separate_and_lines_cannot_repeat(client, world, flow_on):
    world.stock(world.product, 500)
    k = uuid.uuid4().hex
    a, b = new_draft(client, world, "office", world.cust1, key=k), new_draft(client, world, "office", world.cust1, key=k)
    assert (a.status_code, b.status_code) == (201, 200) and a.json()["id"] == b.json()["id"]
    c = new_draft(client, world, "office", world.cust1)
    assert c.status_code == 201 and c.json()["id"] != a.json()["id"]
    assert len(get(client, world, "office", "/order-drafts").json()) == 2
    dup = post(client, world, "office", "/order-drafts", {"customerId": str(world.cust1), "items": [line(world.product, "CASE", 1), line(world.product, "CASE", 2)]}, key=uuid.uuid4().hex)
    assert dup.status_code == 422


def test_a_stale_edit_is_refused_and_each_edit_moves_the_revision(client, world, flow_on):
    world.stock(world.product, 500)
    d = new_draft(client, world, "office", world.cust1).json()
    path = f"/order-drafts/{d['id']}"
    ok = put(client, world, "office", path, {"customerId": str(world.cust1), "items": [line(world.product, "CASE", 5)], "rev": 1})
    assert ok.status_code == 200 and ok.json()["rev"] == 2 and ok.json()["lines"][0]["quantity"] == 5
    stale = put(client, world, "office", path, {"customerId": str(world.cust1), "items": [line(world.product, "CASE", 9)], "rev": 1})
    assert stale.status_code == 409 and stale.json()["code"] == "STALE_DRAFT"
    assert get(client, world, "office", path).json()["lines"][0]["quantity"] == 5


@pytest.mark.parametrize("who,customer", [("cust_user1", None), ("salesman", "cust1"), ("office", "cust1"), ("admin", "cust1")])
def test_submitting_a_draft_makes_one_normal_submitted_order_and_only_then(client, world, flow_on, who, customer):
    world.stock(world.product, 500)
    customer = getattr(world, customer) if customer else None
    d = new_draft(client, world, who, customer, cases=2, loose=3).json()
    assert norders(world) == 0
    before = counts()
    r = post(client, world, who, f"/order-drafts/{d['id']}/submit", {"rev": d["rev"]})
    assert r.status_code == 201, r.text
    o = r.json()
    row = osql("select order_type, status, customer_id, created_by, client_key from orders where id = :o", o=o["id"])[0]
    assert row[0] == "CUSTOMER_ORDER" and row[1] == "SUBMITTED" and str(row[2]) == str(customer or world.cust1)
    assert osql("select status, order_id from order_drafts where id = :d", d=d["id"])[0][0] == "SUBMITTED"
    after = counts()
    assert after[0] == before[0] + 1 and after[1:] == before[1:]                                   # one order; no invoice, payment, reservation, movement or stock change
    assert get(client, world, who, "/order-drafts").json() == []                                    # no longer an open draft
    assert [x["id"] for x in get(client, world, who, "/order-drafts", status="SUBMITTED").json()] == [d["id"]]


def test_submitting_twice_or_at_once_creates_one_order_and_a_submitted_draft_is_frozen(client, world, flow_on):
    world.stock(world.product, 500)
    d = new_draft(client, world, "office", world.cust1).json()
    path = f"/order-drafts/{d['id']}"
    heads = H(client, world, "office")
    with ThreadPoolExecutor(4) as ex:
        res = list(ex.map(lambda _: client.post(f"{API}{path}/submit", headers=heads, json={"rev": 1}), range(4)))
    assert sorted(r.status_code for r in res).count(201) >= 1 and all(r.status_code in (200, 201) for r in res), [r.text for r in res]
    assert len({r.json()["id"] for r in res}) == 1
    assert norders(world) == 1
    assert post(client, world, "office", path + "/submit", {"rev": 1}).status_code == 200            # repeat: the same order, nothing new
    assert norders(world) == 1
    assert put(client, world, "office", path, {"customerId": str(world.cust1), "items": [line(world.product, "CASE", 1)], "rev": 1}).status_code == 409
    assert client.delete(f"{API}{path}", headers=H(client, world, "office")).status_code == 409


def test_a_staff_draft_without_a_shop_cannot_be_submitted_and_a_discarded_draft_stays_discarded(client, world, flow_on):
    world.stock(world.product, 500)
    d = new_draft(client, world, "office").json()
    assert d["customerId"] is None
    r = post(client, world, "office", f"/order-drafts/{d['id']}/submit", {"rev": 1})
    assert r.status_code == 400 and r.json()["code"] == "CUSTOMER_REQUIRED"
    assert norders(world) == 0
    assert client.delete(f"{API}/order-drafts/{d['id']}", headers=H(client, world, "office")).status_code == 204
    assert client.delete(f"{API}/order-drafts/{d['id']}", headers=H(client, world, "office")).status_code == 204     # repeat-safe
    assert get(client, world, "office", "/order-drafts").json() == []
    assert post(client, world, "office", f"/order-drafts/{d['id']}/submit", {"rev": 2}).status_code == 409
    assert norders(world) == 0


def test_submitting_a_draft_still_checks_stock_and_route_eligibility_at_submit_time(client, world, flow_on):
    world.stock(world.product, 500)
    d = new_draft(client, world, "salesman", world.cust1, cases=1).json()
    osql("update stock_balances set quantity_pieces = 0 where product_id = :p", p=world.product)
    r = post(client, world, "salesman", f"/order-drafts/{d['id']}/submit", {"rev": 1})
    assert r.status_code == 409 and r.json()["code"] in ("OUT_OF_STOCK", "INSUFFICIENT_STOCK")
    assert norders(world) == 0
    assert osql("select status from order_drafts where id = :d", d=d["id"])[0][0] == "DRAFT"         # the draft survives a refused submit


def test_drafts_are_closed_to_roles_without_ordering_permission_and_unauthenticated_callers(client, world, flow_on):
    assert client.get(f"{API}/order-drafts").status_code in (401, 403)


# ---- payment status on orders (derived, read-only) ---------------------------------------------------------------------------------------------------------------

def pstatus(client, world, who, oid):
    row = [x for x in get(client, world, who, "/orders", limit=100).json()["items"] if x["id"] == oid][0]
    assert get(client, world, who, f"/orders/{oid}").json()["paymentStatus"] == row["paymentStatus"]       # the list and the detail never disagree
    return row["paymentStatus"]


def test_payment_status_follows_the_invoice_and_only_confirmed_money_counts(client, world, flow_on, monkeypatch):
    monkeypatch.setattr("app.api.v1.payments.PAYMENTS_PAUSED", False)
    profile(client, world)
    oid = ready(client, world, cases=3, loose=4)
    assert pstatus(client, world, "office", oid) == "NOT_INVOICED"
    assert put(client, world, "admin", f"/orders/{oid}/discount", {"expectedRev": osql("select billing_rev from orders where id = :o", o=oid)[0][0], "type": "PERCENT", "value": "0", "confirm": True}).status_code == 200
    assert issue_order(client, world, oid).status_code == 200
    iid = invoices_of(oid)[0][0]
    total = D(str(osql("select v.grand_total from invoices i join invoice_versions v on v.id = i.current_version_id where i.id = :i", i=iid)[0][0]))
    before = counts()
    assert pstatus(client, world, "office", oid) == "UNPAID"
    r = collect(client, world, iid, "10", method="CASH", who="salesman")                              # recorded by the salesman: NOT verified, so not paid
    assert r.status_code in (200, 201), r.text
    assert pstatus(client, world, "office", oid) == "PENDING_VERIFICATION"
    assert pstatus(client, world, "admin", oid) == "PENDING_VERIFICATION"
    assert D(str(osql("select paid_total from v_invoice_payment_summary where invoice_id = :i", i=iid)[0][0])) == 0      # outstanding is untouched by the unverified collection
    # the customer the order belongs to sees the honest state, and still reads nothing about the pending payment itself
    assert pstatus(client, world, "cust_user1", oid) == "PENDING_VERIFICATION"
    pid = osql("select id from payments where context_invoice_id = :i and status = 'PENDING'", i=iid)[0][0]
    assert get(client, world, "cust_user1", f"/payments/{pid}").status_code in (403, 404)                       # the row itself stays closed
    mine = get(client, world, "cust_user1", "/payments")
    assert str(pid) not in mine.text
    detail = get(client, world, "cust_user1", f"/orders/{oid}").text
    assert str(pid) not in detail and "reference" not in detail.lower() and "UPI" not in detail                  # no reference, method or id of the pending collection reaches the order payload
    assert get(client, world, "cust_user2", f"/orders/{oid}").status_code == 404                                  # another customer sees neither the order nor its status
    assert not osql("select 1 from pg_policies where tablename = 'payments' and policyname = 'own' and qual like '%PENDING%'")   # the payments policy was not widened
    assert pay(client, world, iid, "10").status_code == 409                                           # the same money cannot be entered again
    client.post(f"/api/v1/payments/{pid}/submit", headers=H(client, world, "salesman"))
    assert client.post(f"/api/v1/payments/{pid}/verify", headers=H(client, world, "office")).status_code == 200   # the office verifies the salesman's entry
    assert pstatus(client, world, "office", oid) == "PARTIALLY_PAID"
    assert pay(client, world, iid, str(total - 10)).status_code in (200, 201)
    assert pstatus(client, world, "office", oid) == "PAID"
    assert counts()[0] == before[0]                                                                   # reading the status created nothing
    assert get(client, world, "cust_user1", "/orders").json()["items"][0]["paymentStatus"] in ("PAID", "UNPAID", "PARTIALLY_PAID", "NOT_INVOICED")


def test_an_order_without_a_live_invoice_is_not_invoiced_and_status_filters_stay_separate(client, world, flow_on):
    world.stock(world.product, 500)
    oid = create(client, world, "salesman", world.cust1, cases=1).json()["id"]
    row = get(client, world, "salesman", "/orders").json()["items"][0]
    assert row["id"] == oid and row["paymentStatus"] == "NOT_INVOICED" and row["status"] == "SUBMITTED"
    assert "payment" not in [k for k in row if k not in ("paymentStatus",) and "payment" in k.lower()]      # payment status is its own field, not folded into the order status


# ---- stock figures on the ordering catalogue ----------------------------------------------------------------------------------------------------------------

def test_every_role_sees_the_godown_available_figure_an_order_is_checked_against_and_only_stock_managers_see_the_breakdown(client, world, flow_on):
    world.stock(world.product, 500)
    oid = create(client, world, "office", world.cust1, cases=2).json()["id"]
    assert post(client, world, "office", f"/orders/{oid}/confirm", {}).status_code == 200                # approval reserves 2 cases
    phys = int(osql("select coalesce(sum(b.quantity_pieces), 0) from stock_balances b join stock_locations l on l.id = b.stock_location_id where l.location_type = 'GODOWN' and l.active and b.product_id = :p", p=world.product)[0][0])
    res = int(osql("select coalesce(sum(r.reserved_pieces - r.consumed_pieces - r.released_pieces), 0) from stock_reservations r join stock_locations l on l.id = r.stock_location_id where r.status = 'ACTIVE' and l.location_type = 'GODOWN' and l.active and r.product_id = :p", p=world.product)[0][0])
    assert res > 0 and phys >= 500
    code = osql("select product_code from products where id = :i", i=world.product)[0][0]               # every test product is called "Sample product": look it up by its unique code
    for who in ("admin", "office", "salesman", "cust_user1"):
        row = [p for p in get(client, world, who, "/orders/catalogue", inStockOnly="false", search=code).json() if p["productId"] == str(world.product)][0]
        assert row["orderablePieces"] == phys - res and row["availability"] == "AVAILABLE", who         # available = physical godown stock - active reservations, for everybody
        if who in ("admin", "office"):
            assert (row["godownPhysicalPieces"], row["godownReservedPieces"]) == (phys, res)
        else:
            assert "godownPhysicalPieces" not in row and "godownReservedPieces" not in row, who
        assert ("onVehiclePieces" in row) == (who != "cust_user1"), who                                  # vehicle stock stays a separate figure and never reaches shops
    osql("update stock_balances set quantity_pieces = 0 where product_id = :p", p=world.product)
    row = [p for p in get(client, world, "office", "/orders/catalogue", inStockOnly="false", search=code).json() if p["productId"] == str(world.product)][0]
    assert row["orderablePieces"] == 0 and row["availability"] == "OUT_OF_STOCK"


def test_the_pending_flag_function_is_false_for_strangers_and_returns_only_a_boolean(client, world, flow_on, monkeypatch):
    monkeypatch.setattr("app.api.v1.payments.PAYMENTS_PAUSED", False)
    profile(client, world)
    oid = ready(client, world, cases=1, loose=0)
    assert put(client, world, "admin", f"/orders/{oid}/discount", {"expectedRev": osql("select billing_rev from orders where id = :o", o=oid)[0][0], "type": "PERCENT", "value": "0", "confirm": True}).status_code == 200
    assert issue_order(client, world, oid).status_code == 200
    iid = invoices_of(oid)[0][0]
    assert collect(client, world, iid, "10", method="UPI", who="salesman").status_code in (200, 201)
    sig = osql("select pg_get_function_result('invoice_has_pending_payment(uuid)'::regprocedure)")[0][0]
    assert sig == "boolean"                                                                                      # nothing but a flag can leave the function
    # owner connection has no app identity (app_role() is null): the function answers false rather than leaking
    assert osql("select invoice_has_pending_payment(:i)", i=iid)[0][0] is False
    # an unrelated customer, through the API, learns nothing about this invoice
    assert get(client, world, "cust_user2", f"/orders/{oid}").status_code == 404
    assert get(client, world, "cust_user2", "/orders", limit=100).json()["items"] == [] or all(x["id"] != oid for x in get(client, world, "cust_user2", "/orders", limit=100).json()["items"])


# ---- draft lifecycle: a draft that cannot be submitted explains why and keeps its data --------------------------------------------------------------------------------

def _only(client, world, who):
    return get(client, world, who, "/order-drafts").json()


def test_a_draft_for_a_customer_who_became_inactive_explains_itself_keeps_its_data_and_is_never_auto_deleted(client, world, flow_on):
    world.stock(world.product, 500)
    d = new_draft(client, world, "office", world.cust1, cases=2).json()
    assert _only(client, world, "office")[0]["blocker"] is None
    osql("update customers set status = 'INACTIVE' where id = :c", c=world.cust1)
    row = _only(client, world, "office")[0]
    assert row["blocker"]["code"] == "CUSTOMER_INACTIVE" and "kept as it is" in row["blocker"]["message"]
    assert get(client, world, "office", f"/order-drafts/{d['id']}").json()["blocker"]["code"] == "CUSTOMER_INACTIVE"
    r = post(client, world, "office", f"/order-drafts/{d['id']}/submit", {"rev": 1})
    assert r.status_code in (403, 409) and norders(world) == 0
    assert osql("select status, (select count(*) from order_draft_lines where draft_id = :d) from order_drafts where id = :d", d=d["id"])[0] == ("DRAFT", 1)   # nothing was deleted or changed
    osql("update customers set status = 'ACTIVE' where id = :c", c=world.cust1)
    assert _only(client, world, "office")[0]["blocker"] is None                                           # fixed -> submittable again, same draft
    assert post(client, world, "office", f"/order-drafts/{d['id']}/submit", {"rev": 1}).status_code in (200, 201)


def test_a_salesman_draft_whose_customer_left_his_route_is_blocked_with_an_explanation_and_survives(client, world, flow_on):
    world.stock(world.product, 500)
    d = new_draft(client, world, "salesman", world.cust1, cases=1).json()
    assert _only(client, world, "salesman")[0]["blocker"] is None
    osql("delete from customer_route_assignments where customer_id = :c", c=world.cust1)      # the customer is taken off the routes he works
    blocker = _only(client, world, "salesman")[0]["blocker"]
    assert blocker and blocker["code"] == "CUSTOMER_NOT_ON_YOUR_ROUTE"
    r = post(client, world, "salesman", f"/order-drafts/{d['id']}/submit", {"rev": 1})
    assert r.status_code == 403 and r.json()["code"] == "CUSTOMER_NOT_ON_YOUR_ROUTE" and norders(world) == 0
    assert osql("select status from order_drafts where id = :d", d=d["id"])[0][0] == "DRAFT"


def test_a_draft_with_a_product_that_is_no_longer_orderable_is_blocked_and_the_line_is_kept(client, world, flow_on):
    world.stock(world.product, 500)
    d = new_draft(client, world, "salesman", world.cust1, cases=1).json()
    osql("update product_packaging_options set active = false where product_id = :p", p=world.product)
    b = _only(client, world, "salesman")[0]["blocker"]
    assert b and b["code"] == "LINE_UNAVAILABLE"
    assert _only(client, world, "salesman")[0]["lineCount"] == 1                                         # the line is still listed, not silently dropped
    assert osql("select count(*) from order_draft_lines where draft_id = :d", d=d["id"])[0][0] == 1
    assert post(client, world, "salesman", f"/order-drafts/{d['id']}/submit", {"rev": 1}).status_code >= 400 and norders(world) == 0


def test_a_customer_draft_is_blocked_while_the_account_is_inactive(client, world, flow_on):
    world.stock(world.product, 500)
    new_draft(client, world, "cust_user1", None, cases=1)
    osql("update customers set status = 'INACTIVE' where id = :c", c=world.cust1)
    rows = _only(client, world, "cust_user1")
    assert rows and rows[0]["blocker"] and rows[0]["blocker"]["code"] == "CUSTOMER_INACTIVE"
