"""Phase D follow-up: cancelling an order cancels its unissued DRAFT invoice in the same transaction; an issued invoice is never touched. Both feature-flag states, concurrency,
existing drafts and MANUAL independence. Test database only."""
import uuid
from concurrent.futures import ThreadPoolExecutor

from tests.conftest import osql
from tests.test_zz_p1_order_preparation_api import get, post, put
from tests.test_zz_p1_order_preparation_db import API, H, call, confirmed_order, flow_on, rev, submitted_order  # noqa: F401  (flow_on is a fixture)
from tests.test_zz_d_approval_and_invoice import invoices_of, issue, profile, ready


def decided(client, world):
    """A prepared order whose discount is settled (flag ON)."""
    oid = ready(client, world)
    assert put(client, world, "admin", f"/orders/{oid}/discount", {"expectedRev": rev(oid), "type": "NONE", "value": "0", "confirm": True}).status_code == 200
    return oid


def legacy_draft(world, oid):
    return call(world, "office", "select order_generate_invoice(:o, :r, :k)", o=oid, r=rev(oid), k=uuid.uuid4().hex)[0][0]   # an existing draft made by the database function


def inv_row(i):
    return osql("select status, invoice_number, cancelled_by, cancel_reason, order_id, current_version_id from invoices where id = :i", i=i)[0]


def audits(entity, eid, action):
    return osql("select actor_user_id, after_data from audit_logs where entity_type = :e and entity_id = :i and action = :a", e=entity, i=eid, a=action)


def cancel(client, world, who, oid, reason="customer asked"):
    return post(client, world, who, f"/orders/{oid}/cancel", {"reason": reason})


def test_cancelling_an_order_cancels_its_draft_and_keeps_the_record_and_audit(client, world, flow_on):
    profile(client, world)
    oid = decided(client, world)
    d = legacy_draft(world, oid)
    before = inv_row(d)
    assert before[0] == "DRAFT"
    r = cancel(client, world, "office", oid)
    assert r.status_code == 200 and r.json()["status"] == "CANCELLED"
    after = inv_row(d)
    assert after[0] == "CANCELLED" and after[2] == world.office and "Order cancelled" in after[3] and "customer asked" in after[3]
    assert after[1] == before[1] and after[4] == before[4] and after[5] == before[5]                 # same row, number, order link and amount: the record is kept
    assert get(client, world, "office", f"/invoices/{d}").status_code == 200                           # still readable
    ev = audits("invoice", d, "invoice.cancelled")
    assert len(ev) == 1 and ev[0][0] == world.office and ev[0][1]["orderId"] == str(oid)
    oev = audits("order", oid, "order.cancelled")
    assert len(oev) == 1 and oev[0][1]["cancelledDraftInvoices"] == [str(d)]


def test_cancelling_an_order_without_an_invoice_still_works_and_records_none(client, world, flow_on):
    profile(client, world)
    oid = decided(client, world)
    assert cancel(client, world, "admin", oid).status_code == 200
    assert invoices_of(oid) == [] and audits("order", oid, "order.cancelled")[0][1]["cancelledDraftInvoices"] == []


def test_an_issued_invoice_is_never_touched_and_blocks_the_cancel(client, world, flow_on):
    profile(client, world)
    oid = decided(client, world)
    assert issue(client, world, oid).status_code == 200
    d = invoices_of(oid)[0][0]
    before = inv_row(d)
    r = cancel(client, world, "admin", oid)
    assert r.status_code == 409 and r.json()["code"] == "ORDER_HAS_ISSUED_INVOICE", r.text
    assert inv_row(d) == before and osql("select status from orders where id = :o", o=oid)[0][0] == "INVOICED"
    assert audits("order", oid, "order.cancelled") == [] and audits("invoice", d, "invoice.cancelled") == []


def test_a_refused_cancel_changes_nothing(client, world, flow_on):
    profile(client, world)
    oid = decided(client, world)
    d = legacy_draft(world, oid)
    r = post(client, world, "salesman", f"/orders/{oid}/cancel", {"reason": "x"})
    assert r.status_code in (403, 404)
    r = post(client, world, "office", f"/orders/{oid}/cancel", {"reason": ""})                           # staff must give a reason
    assert r.status_code >= 400
    assert inv_row(d)[0] == "DRAFT" and osql("select status from orders where id = :o", o=oid)[0][0] == "CONFIRMED"


def test_cancelling_twice_cancels_the_draft_once(client, world, flow_on):
    profile(client, world)
    oid = decided(client, world)
    d = legacy_draft(world, oid)
    assert cancel(client, world, "office", oid).status_code == 200
    assert cancel(client, world, "office", oid).status_code >= 400
    assert len(audits("invoice", d, "invoice.cancelled")) == 1 and len(audits("order", oid, "order.cancelled")) == 1


def test_concurrent_cancels_cancel_the_draft_exactly_once(client, world, flow_on):
    profile(client, world)
    oid = decided(client, world)
    d = legacy_draft(world, oid)
    with ThreadPoolExecutor(2) as ex:
        codes = sorted(f.result().status_code for f in [ex.submit(cancel, client, world, "office", oid), ex.submit(cancel, client, world, "admin", oid)])
    assert codes[0] == 200 and codes[1] >= 400, codes
    assert inv_row(d)[0] == "CANCELLED" and len(audits("invoice", d, "invoice.cancelled")) == 1 and len(audits("order", oid, "order.cancelled")) == 1


def test_cancel_racing_the_issue_of_a_draft_never_leaves_an_issued_invoice_on_a_cancelled_order(client, world, flow_on):
    profile(client, world)
    for _ in range(3):
        oid = decided(client, world)
        d = legacy_draft(world, oid)
        with ThreadPoolExecutor(2) as ex:
            a = ex.submit(cancel, client, world, "office", oid)
            b = ex.submit(post, client, world, "office", f"/invoices/{d}/issue")
            ra, rb = a.result(), b.result()
        status = osql("select status from orders where id = :o", o=oid)[0][0]
        inv = inv_row(d)[0]
        assert not (status == "CANCELLED" and inv == "ISSUED"), (ra.status_code, ra.text[:120], rb.status_code, status, inv)
        assert (ra.status_code == 200) == (status == "CANCELLED")
        assert inv in ("CANCELLED", "ISSUED") if ra.status_code == 200 or rb.status_code == 200 else inv == "DRAFT"


def test_an_existing_draft_is_usable_until_the_order_is_cancelled(client, world, flow_on):
    profile(client, world)
    oid = decided(client, world)
    d = legacy_draft(world, oid)
    assert post(client, world, "office", f"/orders/{oid}/sync-invoice", {"expectedRev": rev(oid)}).status_code == 200
    assert cancel(client, world, "office", oid).status_code == 200
    r = post(client, world, "office", f"/invoices/{d}/issue")
    assert r.status_code == 409 and inv_row(d)[0] == "CANCELLED"


def test_flag_on_rejects_new_order_linked_drafts_and_manual_is_unaffected(client, world, flow_on):
    profile(client, world)
    oid = decided(client, world)
    for path, body in ((f"/orders/{oid}/generate-invoice", {"expectedRev": rev(oid)}), ("/invoices", {"orderId": str(oid)})):
        r = post(client, world, "office", path, body, key=uuid.uuid4().hex)
        assert r.status_code == 409 and r.json()["code"] == "ORDER_DRAFTS_RETIRED", (path, r.text)
    assert invoices_of(oid) == []
    world.stock(world.product, 500)
    m = post(client, world, "office", "/invoices", {"customerId": str(world.cust1), "lines": [{"productId": str(world.product), "cases": 1, "pieces": 0, "lineType": "ORDERED", "ratePerCase": "300.00"}]}, key=uuid.uuid4().hex)
    assert m.status_code == 201 and m.json()["sourceType"] == "MANUAL"
    assert cancel(client, world, "office", oid).status_code == 200
    assert osql("select status from invoices where id = :i", i=m.json()["id"])[0][0] == "DRAFT"         # a MANUAL draft belongs to no order and is not cancelled with one


def test_flag_off_keeps_the_legacy_endpoints_and_cancel_cancels_their_draft(client, world):
    profile(client, world)
    assert osql("select count(*) from app_settings where setting_key = 'orders.preparation_flow'")[0][0] == 0      # OFF by default
    o = confirmed_order(client, world)
    r = client.post(f"{API}/invoices", headers=H(client, world, "office"), json={"orderId": str(o)})
    assert r.status_code in (200, 201), r.text                                                         # legacy order-to-draft still works with the flag off
    d = r.json()["id"]
    assert r.json().get("sourceType") != "MANUAL" and str(osql("select order_id from invoices where id = :i", i=d)[0][0]) == str(o)
    assert post(client, world, "office", f"/orders/{o}/generate-invoice", {"expectedRev": 0}, key=uuid.uuid4().hex).status_code == 409    # the new flow routes stay off
    assert cancel(client, world, "office", o).status_code == 200
    assert inv_row(d)[0] == "CANCELLED" and len(audits("invoice", d, "invoice.cancelled")) == 1


def test_flag_off_an_issued_legacy_invoice_blocks_the_cancel(client, world):
    profile(client, world)
    o = confirmed_order(client, world)
    d = client.post(f"{API}/invoices", headers=H(client, world, "office"), json={"orderId": str(o)}).json()["id"]
    assert post(client, world, "office", f"/invoices/{d}/issue").status_code == 200
    before = inv_row(d)
    r = cancel(client, world, "admin", o)
    assert r.status_code >= 400
    assert inv_row(d) == before and inv_row(d)[0] == "ISSUED"


def test_a_customer_can_still_cancel_their_own_submitted_order(client, world, flow_on):
    oid = submitted_order(client, world)
    r = client.post(f"{API}/orders/{oid}/cancel", headers=H(client, world, "cust_user1"), json={"reason": "changed my mind"})
    assert r.status_code == 200 and r.json()["status"] == "CANCELLED"
