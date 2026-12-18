"""Phase D: order approval / rejection, discount approval integration and one-step invoice issuing. Test database only (the feature flag is switched on by `flow_on`).

Covers: who may approve or reject, the record that is kept (actor, time, reason / note), duplicate and concurrent actions, a pending discount request that changes no amount, the
approved discount reaching the bill, one invoice per order, the invoice being a snapshot of the approved order, and issued invoices being immutable. MANUAL invoices stay independent."""
import uuid
from concurrent.futures import ThreadPoolExecutor
from decimal import Decimal

from tests.conftest import osql
from tests.test_zz_p1_order_preparation_api import get, post, put
from tests.test_zz_p1_order_preparation_db import (API, PROFILE, H, call, confirmed_order, flow_on, items, prepare, rev, submitted_order)  # noqa: F401  (flow_on is a fixture)


def profile(client, world):
    assert client.put(f"{API}/agency/profile", headers=H(client, world, "admin"), json=PROFILE).status_code == 200


def set_default(world, typ, val):
    osql("update customers set discount_type = :t, discount_value = :v where id = :c", t=typ, v=val, c=world.cust1)


def order_row(oid):
    return osql("select status, confirmed_by, confirmed_at, rejected_by, rejected_at, discount_type, discount_amount, final_amount, prepared_subtotal, preparation_status from orders where id = :o", o=oid)[0]


def audit_count(oid, action):
    return osql("select count(*) from audit_logs where entity_type = 'order' and entity_id = :o and action = :a", o=oid, a=action)[0][0]


def reservations(oid):
    return osql("select count(*) from stock_reservations where order_id = :o", o=oid)[0][0]


def invoices_of(oid):
    return osql("select id, status, invoice_number, source_type from invoices where order_id = :o order by created_at", o=oid)


def issue(client, world, oid, who="office", key=None, rev_=None):
    return post(client, world, who, f"/orders/{oid}/issue-invoice", {"expectedRev": rev(oid) if rev_ is None else rev_}, key=key or uuid.uuid4().hex)


def ready(client, world, per_item=None, default=None, **kw):
    """A prepared order (flow on), the discount NOT yet decided."""
    set_default(world, *(default or (None, 0)))
    oid = confirmed_order(client, world, **kw)
    prepare(world, oid, per_item)
    return oid


# ---- 1. order approval and rejection -------------------------------------------------------------------------------------------------------------------------------

def test_only_admin_and_office_approve_and_the_actor_time_and_note_are_recorded(client, world, flow_on):
    oid = submitted_order(client, world)
    for who in ("salesman", "cust_user1", "cust_user2"):
        assert post(client, world, who, f"/orders/{oid}/confirm", {}).status_code == 403, who
    assert order_row(oid)[0] == "SUBMITTED" and reservations(oid) == 0
    r = post(client, world, "office", f"/orders/{oid}/confirm", {"note": "stock checked"})
    assert r.status_code == 200, r.text
    st, by, at, rby, rat, *_ = order_row(oid)
    assert st == "CONFIRMED" and by == world.office and at is not None and rby is None and rat is None
    assert audit_count(oid, "order.confirmed") == 1
    detail = osql("select after_data from audit_logs where entity_type = 'order' and entity_id = :o and action = 'order.confirmed'", o=oid)[0][0]
    assert (detail or {}).get("note") == "stock checked"
    staff = get(client, world, "admin", f"/orders/{oid}").json()
    assert staff["status"] == "CONFIRMED" and staff.get("confirmedByName") and staff.get("confirmedAt")
    own = get(client, world, "cust_user1", f"/orders/{oid}").json()
    assert "confirmedByName" not in own and "internal" not in own and "pendingDiscountRequest" not in own     # the customer sees the status, not the reviewer's record
    other = get(client, world, "cust_user2", f"/orders/{oid}")
    assert other.status_code in (403, 404)


def test_an_admin_can_approve_too_and_a_note_is_optional(client, world, flow_on):
    oid = submitted_order(client, world)
    assert post(client, world, "admin", f"/orders/{oid}/confirm", {}).status_code == 200
    assert order_row(oid)[1] == world.admin


def test_a_second_approval_is_refused_and_keeps_one_set_of_reservations(client, world, flow_on):
    oid = submitted_order(client, world, cases=2, loose=3)
    assert post(client, world, "office", f"/orders/{oid}/confirm", {}).status_code == 200
    before = (reservations(oid), order_row(oid)[2])
    for who in ("office", "admin"):
        r = post(client, world, who, f"/orders/{oid}/confirm", {})
        assert r.status_code == 409, (who, r.status_code, r.text)
    assert (reservations(oid), order_row(oid)[2]) == before and audit_count(oid, "order.confirmed") == 1


def test_a_rejected_order_cannot_be_approved_and_an_approved_one_cannot_be_rejected(client, world, flow_on):
    a = submitted_order(client, world)
    assert post(client, world, "office", f"/orders/{a}/reject", {"reason": "out of stock this week"}).status_code == 200
    assert post(client, world, "office", f"/orders/{a}/confirm", {}).status_code == 409
    assert order_row(a)[0] == "REJECTED" and reservations(a) == 0
    b = confirmed_order(client, world)
    r = post(client, world, "admin", f"/orders/{b}/reject", {"reason": "changed my mind"})
    assert r.status_code == 409, r.text
    assert order_row(b)[0] == "CONFIRMED"


def test_rejection_records_actor_time_and_reason_for_the_creator_and_is_repeat_safe(client, world, flow_on):
    oid = submitted_order(client, world)
    for who in ("salesman", "cust_user1", "cust_user2"):
        assert post(client, world, who, f"/orders/{oid}/reject", {"reason": "not allowed"}).status_code == 403, who
    assert post(client, world, "office", f"/orders/{oid}/reject", {"reason": "x"}).status_code == 422          # a real reason is required
    assert order_row(oid)[0] == "SUBMITTED"
    r = post(client, world, "office", f"/orders/{oid}/reject", {"reason": "Price list is being revised", "internalNote": "customer is over the credit limit"})
    assert r.status_code == 200, r.text
    st, _, _, rby, rat, *_ = order_row(oid)
    assert st == "REJECTED" and rby == world.office and rat is not None
    assert post(client, world, "admin", f"/orders/{oid}/reject", {"reason": "Price list is being revised"}).status_code == 200   # repeat: no change
    assert audit_count(oid, "order.rejected") == 1 and order_row(oid)[3] == world.office
    mine = get(client, world, "cust_user1", f"/orders/{oid}").json()
    assert mine["rejectionReason"] == "Price list is being revised" and "internal" not in mine and "credit limit" not in str(mine)
    staff = get(client, world, "admin", f"/orders/{oid}").json()
    assert staff["internal"]["internalRejectionNote"] == "customer is over the credit limit" and staff.get("rejectedByName")
    assert get(client, world, "cust_user2", f"/orders/{oid}").status_code in (403, 404)


def test_concurrent_approvals_produce_exactly_one_approval(client, world, flow_on):
    oid = submitted_order(client, world, cases=2, loose=3)
    who = ["office", "admin", "office", "admin"]
    heads = {w: H(client, world, w) for w in set(who)}
    with ThreadPoolExecutor(4) as ex:
        codes = list(ex.map(lambda w: client.post(f"{API}/orders/{oid}/confirm", headers=heads[w], json={}).status_code, who))
    assert sorted(codes) == [200, 409, 409, 409], codes
    assert order_row(oid)[0] == "CONFIRMED" and reservations(oid) == len(items(oid)) and audit_count(oid, "order.confirmed") == 1


def test_a_racing_approval_and_rejection_leave_one_consistent_outcome(client, world, flow_on):
    oid = submitted_order(client, world)
    h = {w: H(client, world, w) for w in ("office", "admin")}
    with ThreadPoolExecutor(2) as ex:
        a = ex.submit(lambda: client.post(f"{API}/orders/{oid}/confirm", headers=h["office"], json={}).status_code)
        b = ex.submit(lambda: client.post(f"{API}/orders/{oid}/reject", headers=h["admin"], json={"reason": "decided to decline"}).status_code)
        ca, cb = a.result(), b.result()
    assert sorted([ca, cb])[0] == 200 and sorted([ca, cb])[1] == 409, (ca, cb)
    st = order_row(oid)[0]
    assert (st == "CONFIRMED" and reservations(oid) > 0 and ca == 200) or (st == "REJECTED" and reservations(oid) == 0 and cb == 200)


# ---- 2. discount approval integration ---------------------------------------------------------------------------------------------------------------------------------

def test_a_pending_request_changes_no_amount_reaches_no_outsider_and_blocks_the_invoice(client, world, flow_on):
    profile(client, world)
    oid = ready(client, world)
    r = post(client, world, "office", f"/orders/{oid}/discount/request", {"expectedRev": rev(oid), "type": "PERCENT", "value": "10", "reason": "bulk buyer"})
    assert r.status_code == 200, r.text
    rid = r.json()["discountRequestId"]
    row = order_row(oid)
    assert row[5] is None and row[6] is None and row[7] is None                                 # nothing is applied while the request is pending
    mine = get(client, world, "cust_user1", f"/orders/{oid}").json()
    assert mine.get("discountAmount") is None and mine.get("finalAmount") is None and "pendingDiscountRequest" not in mine and "bulk buyer" not in str(mine)
    for who in ("admin", "office"):
        d = get(client, world, who, f"/orders/{oid}").json()
        assert d["pendingDiscountRequest"]["id"] == rid and d["pendingDiscountRequest"]["discountType"] == "PERCENT" and d.get("discountAmount") is None
    for who in ("salesman", "cust_user1", "cust_user2"):
        assert get(client, world, who, "/orders/discount-requests").status_code == 403, who
        assert post(client, world, who, f"/orders/{oid}/discount/request", {"expectedRev": rev(oid), "type": "PERCENT", "value": "5"}).status_code == 403, who
        assert post(client, world, who, f"/orders/discount-requests/{rid}/decide", {"approve": True}).status_code == 403, who
    assert post(client, world, "office", f"/orders/discount-requests/{rid}/decide", {"approve": True}).status_code == 403    # office never approves
    assert issue(client, world, oid).status_code == 409 and invoices_of(oid) == []
    d = post(client, world, "admin", f"/orders/discount-requests/{rid}/decide", {"approve": True, "note": "ok"})
    assert d.status_code == 200 and d.json()["result"] == "APPROVED", d.text
    row = order_row(oid)
    assert row[5] == "PERCENT" and row[6] == row[8] / 10 and row[7] == round(row[8] - row[6])
    mine = get(client, world, "cust_user1", f"/orders/{oid}").json()
    assert Decimal(mine["discountAmount"]) == row[6] and Decimal(mine["finalAmount"]) == row[7]       # approved: now part of the bill everyone who may read the order sees
    after = get(client, world, "office", f"/orders/{oid}").json()
    assert after["pendingDiscountRequest"] is None and after["lastDiscountDecision"]["status"] == "APPROVED"


def test_a_rejected_request_keeps_the_amount_and_the_office_sees_why(client, world, flow_on):
    oid = ready(client, world)
    rid = post(client, world, "office", f"/orders/{oid}/discount/request", {"expectedRev": rev(oid), "type": "FIXED", "value": "20"}).json()["discountRequestId"]
    assert post(client, world, "admin", f"/orders/discount-requests/{rid}/decide", {"approve": False}).status_code == 400     # a reason is required
    assert post(client, world, "admin", f"/orders/discount-requests/{rid}/decide", {"approve": False, "note": "margin too thin"}).status_code == 200
    assert order_row(oid)[6] is None
    d = get(client, world, "office", f"/orders/{oid}").json()
    assert d["lastDiscountDecision"]["status"] == "REJECTED" and d["lastDiscountDecision"]["decisionNote"] == "margin too thin" and d["pendingDiscountRequest"] is None
    assert post(client, world, "admin", f"/orders/discount-requests/{rid}/decide", {"approve": True}).status_code == 409        # decided once, never again


def test_the_administrator_can_authorise_a_discount_directly_and_only_the_administrator(client, world, flow_on):
    oid = ready(client, world)
    assert put(client, world, "office", f"/orders/{oid}/discount", {"expectedRev": rev(oid), "type": "PERCENT", "value": "5", "confirm": True}).status_code == 403
    r = put(client, world, "admin", f"/orders/{oid}/discount", {"expectedRev": rev(oid), "type": "PERCENT", "value": "5", "confirm": True, "reason": "regular customer"})
    assert r.status_code == 200, r.text
    assert order_row(oid)[5] == "PERCENT" and Decimal(str(order_row(oid)[6])) == Decimal(str(order_row(oid)[8])) * 5 / 100
    for who in ("salesman", "cust_user1"):
        assert put(client, world, who, f"/orders/{oid}/discount", {"expectedRev": rev(oid), "type": "PERCENT", "value": "50", "confirm": True}).status_code == 403
        assert post(client, world, who, f"/orders/{oid}/discount/confirm", {"expectedRev": rev(oid)}).status_code == 403
        assert post(client, world, who, f"/orders/{oid}/discount/apply-default", {"expectedRev": rev(oid)}).status_code == 403


def test_a_correction_before_the_invoice_clears_the_approval_is_audited_and_needs_the_administrator(client, world, flow_on):
    profile(client, world)
    oid = ready(client, world, cases=3)
    assert put(client, world, "admin", f"/orders/{oid}/discount", {"expectedRev": rev(oid), "type": "PERCENT", "value": "10", "confirm": True}).status_code == 200
    rows = items(oid)
    call(world, "office", "select order_prepare_set(:o, cast(:l as jsonb), :r)", o=oid, l='[{"orderItemId": "%s", "preparedPieces": %d}]' % (rows[0][0], max(rows[0][1] - 1, 1)), r=rev(oid))
    row = order_row(oid)
    assert row[7] is None and row[9] == "IN_PREPARATION" and audit_count(oid, "order.prepared_changed") == 1          # the confirmed discount is cleared by the correction, and it is audited
    call(world, "office", "select order_prepare_confirm(:o, :r)", o=oid, r=rev(oid))
    assert post(client, world, "office", f"/orders/{oid}/discount/confirm", {"expectedRev": rev(oid)}).status_code == 403      # office cannot re-confirm an administrator's discount
    assert issue(client, world, oid).status_code == 409 and invoices_of(oid) == []
    assert post(client, world, "admin", f"/orders/{oid}/discount/confirm", {"expectedRev": rev(oid)}).status_code == 200
    assert issue(client, world, oid).status_code == 200


# ---- 3. invoice generation and issue ---------------------------------------------------------------------------------------------------------------------------------------------

def test_issuing_is_one_step_with_no_draft_and_the_invoice_is_a_snapshot_of_the_approved_order(client, world, flow_on):
    profile(client, world)
    oid = ready(client, world, cases=3, loose=4, per_item={0: 20})
    assert put(client, world, "admin", f"/orders/{oid}/discount", {"expectedRev": rev(oid), "type": "PERCENT", "value": "10", "confirm": True}).status_code == 200
    r = issue(client, world, oid)
    assert r.status_code == 200, r.text
    inv = invoices_of(oid)
    assert len(inv) == 1 and inv[0][1] == "ISSUED" and inv[0][2] and inv[0][3] == "ORDER"
    assert not [x for x in osql("select status from invoices where order_id = :o", o=oid) if x[0] == "DRAFT"]
    row = order_row(oid)
    v = osql("""select v.subtotal, v.discount_total, v.grand_total, v.cgst_total + v.sgst_total + v.igst_total from invoices i join invoice_versions v on v.id = i.current_version_id where i.id = :i""", i=inv[0][0])[0]
    assert (v[0], v[1], v[2], v[3]) == (row[8], row[6], row[7], 0)                                  # = prepared subtotal, approved discount, approved final amount, no tax
    lines = osql("""select ii.order_item_id, ii.quantity_pieces from invoice_items ii join invoices i on i.current_version_id = ii.invoice_version_id where i.id = :i and ii.line_type = 'ORDERED'""", i=inv[0][0])
    prep = {x[0]: x[2] for x in osql("select id, quantity_pieces, prepared_pieces from order_items where order_id = :o and prepared_pieces > 0", o=oid)}
    assert {x[0]: x[1] for x in lines} == prep
    body = r.json()
    assert body["generatedInvoiceId"] == str(inv[0][0]) and body["invoice"]["status"] == "ISSUED"


def test_repeating_the_issue_returns_the_same_invoice_and_never_a_second(client, world, flow_on):
    profile(client, world)
    oid = ready(client, world)
    assert put(client, world, "admin", f"/orders/{oid}/discount", {"expectedRev": rev(oid), "type": "NONE", "value": "0", "confirm": True}).status_code == 200
    first = issue(client, world, oid, key="k-" + uuid.uuid4().hex)
    assert first.status_code == 200, first.text
    for who in ("office", "admin"):
        again = issue(client, world, oid, who=who)
        assert again.status_code == 200 and again.json()["generatedInvoiceId"] == first.json()["generatedInvoiceId"]
    assert len(invoices_of(oid)) == 1


def test_concurrent_issues_create_exactly_one_issued_invoice(client, world, flow_on):
    profile(client, world)
    oid = ready(client, world)
    assert put(client, world, "admin", f"/orders/{oid}/discount", {"expectedRev": rev(oid), "type": "NONE", "value": "0", "confirm": True}).status_code == 200
    r = rev(oid)
    h = {w: H(client, world, w) for w in ("office", "admin")}
    who = ["office", "admin", "office", "admin"]
    with ThreadPoolExecutor(4) as ex:
        res = list(ex.map(lambda w: client.post(f"{API}/orders/{oid}/issue-invoice", headers={**h[w], "Idempotency-Key": uuid.uuid4().hex}, json={"expectedRev": r}), who))
    assert all(x.status_code == 200 for x in res), [(x.status_code, x.text[:120]) for x in res]
    assert len({x.json()["generatedInvoiceId"] for x in res}) == 1
    inv = invoices_of(oid)
    assert len(inv) == 1 and inv[0][1] == "ISSUED"


def test_a_refused_issue_leaves_no_invoice_and_no_draft_behind(client, world, flow_on):
    profile(client, world)
    # not prepared at all
    a = confirmed_order(client, world)
    assert issue(client, world, a, rev_=0).status_code == 409
    # prepared, discount not decided
    b = ready(client, world)
    assert issue(client, world, b).status_code == 409
    # a stale screen
    assert put(client, world, "admin", f"/orders/{b}/discount", {"expectedRev": rev(b), "type": "NONE", "value": "0", "confirm": True}).status_code == 200
    assert issue(client, world, b, rev_=rev(b) - 1).status_code == 409
    # a rejected order
    c = submitted_order(client, world)
    post(client, world, "office", f"/orders/{c}/reject", {"reason": "cannot supply this"})
    assert issue(client, world, c, rev_=0).status_code in (409, 422)
    for o in (a, b, c):
        assert invoices_of(o) == []
    assert issue(client, world, b).status_code == 200


def test_an_issued_invoice_and_its_order_figures_can_no_longer_be_changed(client, world, flow_on):
    profile(client, world)
    oid = ready(client, world, cases=3)
    assert put(client, world, "admin", f"/orders/{oid}/discount", {"expectedRev": rev(oid), "type": "PERCENT", "value": "10", "confirm": True}).status_code == 200
    assert issue(client, world, oid).status_code == 200
    inv_id = invoices_of(oid)[0][0]
    snap = osql("select v.subtotal, v.discount_total, v.grand_total from invoices i join invoice_versions v on v.id = i.current_version_id where i.id = :i", i=inv_id)[0]
    row = items(oid)[0]
    assert put(client, world, "office", f"/orders/{oid}/preparation", {"expectedRev": rev(oid), "lines": [{"orderItemId": str(row[0]), "preparedPieces": 1}]}).status_code == 409
    assert put(client, world, "admin", f"/orders/{oid}/discount", {"expectedRev": rev(oid), "type": "PERCENT", "value": "50", "confirm": True}).status_code == 409
    assert post(client, world, "admin", f"/orders/{oid}/discount/apply-default", {"expectedRev": rev(oid)}).status_code in (409, 422)
    assert put(client, world, "office", f"/invoices/{inv_id}", {"notes": "edit"}).status_code in (400, 403, 404, 409, 422)
    set_default(world, "PERCENT", 90)                                                                   # later changes to the customer never reach an issued invoice
    again = osql("select v.subtotal, v.discount_total, v.grand_total from invoices i join invoice_versions v on v.id = i.current_version_id where i.id = :i", i=inv_id)[0]
    assert again == snap
    set_default(world, None, 0)


def test_only_authorised_staff_issue_an_order_invoice_and_the_feature_flag_defaults_off(client, world):
    oid = submitted_order(client, world)
    assert post(client, world, "office", f"/orders/{oid}/issue-invoice", {"expectedRev": 0}, key=uuid.uuid4().hex).status_code == 409       # flag OFF (the default): FEATURE_OFF
    osql("insert into app_settings (setting_key, setting_value) values ('orders.preparation_flow', 'true'::jsonb) on conflict (setting_key) do update set setting_value = excluded.setting_value")
    try:
        for who in ("salesman", "cust_user1", "cust_user2"):
            assert issue(client, world, oid, who=who, rev_=0).status_code == 403, who
    finally:
        osql("delete from app_settings where setting_key = 'orders.preparation_flow'")


def test_manual_invoices_stay_independent_of_the_order_flow(client, world, flow_on):
    profile(client, world)
    world.stock(world.product, 500)
    m = post(client, world, "office", "/invoices", {"customerId": str(world.cust1), "lines": [{"productId": str(world.product), "cases": 1, "pieces": 0, "lineType": "ORDERED", "ratePerCase": "300.00"}]}, key=uuid.uuid4().hex)
    assert m.status_code == 201, m.text
    mid = m.json()["id"]
    assert m.json()["sourceType"] == "MANUAL" and osql("select order_id from invoices where id = :i", i=mid)[0][0] is None
    assert post(client, world, "office", f"/invoices/{mid}/issue").status_code == 200
    oid = ready(client, world)
    assert put(client, world, "admin", f"/orders/{oid}/discount", {"expectedRev": rev(oid), "type": "NONE", "value": "0", "confirm": True}).status_code == 200
    assert issue(client, world, oid).status_code == 200
    ids = {str(x[0]) for x in invoices_of(oid)}
    assert mid not in ids and osql("select status from invoices where id = :i", i=mid)[0][0] == "ISSUED"
    post(client, world, "office", "/invoices", {"orderId": str(oid)}, key=uuid.uuid4().hex)            # the old order-to-draft route can never add a second invoice to the order
    assert len(invoices_of(oid)) == 1


def test_new_order_linked_drafts_are_retired_but_existing_drafts_stay_usable_and_manual_is_untouched(client, world, flow_on):
    profile(client, world)
    oid = ready(client, world)
    assert put(client, world, "admin", f"/orders/{oid}/discount", {"expectedRev": rev(oid), "type": "NONE", "value": "0", "confirm": True}).status_code == 200
    r = post(client, world, "office", f"/orders/{oid}/generate-invoice", {"expectedRev": rev(oid)}, key=uuid.uuid4().hex)
    assert r.status_code == 409 and r.json()["code"] == "ORDER_DRAFTS_RETIRED", r.text
    r = post(client, world, "office", "/invoices", {"orderId": str(oid)}, key=uuid.uuid4().hex)
    assert r.status_code == 409 and r.json()["code"] == "ORDER_DRAFTS_RETIRED", r.text
    assert invoices_of(oid) == []
    # a draft that already exists (legacy data, made by the database function) can still be synchronised, read and issued
    draft = call(world, "office", "select order_generate_invoice(:o, :r, :k)", o=oid, r=rev(oid), k=uuid.uuid4().hex)[0][0]
    assert get(client, world, "office", f"/invoices/{draft}").status_code == 200
    assert post(client, world, "office", f"/orders/{oid}/sync-invoice", {"expectedRev": rev(oid)}).status_code == 200
    assert post(client, world, "office", f"/invoices/{draft}/issue").status_code == 200
    assert issue(client, world, oid).json()["generatedInvoiceId"] == str(draft)           # Issue invoice on an already-issued order returns that invoice, never a second
    assert len(invoices_of(oid)) == 1
