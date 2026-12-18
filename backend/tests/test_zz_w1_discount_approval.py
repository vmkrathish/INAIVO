"""W1: the customer's default discount is snapshotted on the order; office staff REQUEST a discount, only an administrator approves or applies one; nothing is invoiced around
an undecided request; a changed order makes a request stale. Test database only (the feature flag is switched on by `flow_on`)."""
from decimal import Decimal

from tests.conftest import osql
from tests.test_zz_p1_order_preparation_api import get, post, prepared, put  # noqa: F401
from tests.test_zz_p1_order_preparation_db import (API, PROFILE, H, call, confirmed_order, flow_on, generate, prepare, refused, rev, submitted_order)  # noqa: F401  (flow_on is a fixture)


def set_default(world, typ, val):
    osql("update customers set discount_type = :t, discount_value = :v where id = :c", t=typ, v=val, c=world.cust1)


def order_row(oid):
    return osql("select discount_type, discount_amount, final_amount, default_discount_type, default_discount_value, prepared_subtotal from orders where id = :o", o=oid)[0]


def test_the_default_discount_is_a_snapshot_that_later_profile_changes_never_touch(client, world, flow_on):
    set_default(world, "PERCENT", 10)
    first = submitted_order(client, world)
    set_default(world, "FIXED", 25)
    second = submitted_order(client, world)
    set_default(world, None, 0)
    third = submitted_order(client, world)
    assert order_row(first)[3:5] == ("PERCENT", Decimal("10.00"))
    assert order_row(second)[3:5] == ("FIXED", Decimal("25.00"))
    assert order_row(third)[3:5] == (None, None)
    assert order_row(first)[3:5] == ("PERCENT", Decimal("10.00"))                              # still the value it was created with
    refused(world, "admin", "update orders set default_discount_type = 'FIXED' where id = :o", None, o=first)


def test_a_client_cannot_choose_the_default_discount_of_its_own_order(client, world, flow_on):
    set_default(world, None, 0)
    oid = submitted_order(client, world)
    assert order_row(oid)[3] is None
    refused(world, "cust_user1", "update orders set default_discount_type = 'PERCENT', default_discount_value = 90 where id = :o", None, o=oid)


def test_the_default_is_applied_by_staff_as_the_authorised_discount(client, world, flow_on):
    set_default(world, "PERCENT", 10)
    oid = confirmed_order(client, world)
    prepare(world, oid)
    r = post(client, world, "office", f"/orders/{oid}/discount/apply-default", {"expectedRev": rev(oid)})
    assert r.status_code == 200, r.text
    typ, amt, final, dtyp, dval, sub = order_row(oid)
    assert (typ, dtyp) == ("PERCENT", "PERCENT") and amt == sub / 10 and final == round(sub - amt)
    generate(world, oid)                                                                        # invoice carries the authorised discount
    assert osql("select count(*) from invoices where order_id = :o", o=oid)[0][0] == 1


def test_applying_a_default_when_there_is_none_is_refused(client, world, flow_on):
    set_default(world, None, 0)
    oid = confirmed_order(client, world)
    prepare(world, oid)
    r = post(client, world, "office", f"/orders/{oid}/discount/apply-default", {"expectedRev": rev(oid)})
    assert r.status_code in (409, 422), r.text


def test_office_cannot_authorise_its_own_discount_by_any_route(client, world, flow_on):
    set_default(world, None, 0)
    oid = confirmed_order(client, world)
    prepare(world, oid)
    refused(world, "office", "select order_discount_set(:o, 'PERCENT', 5, 'x', :r)", "42501", o=oid, r=rev(oid))
    r = put(client, world, "office", f"/orders/{oid}/discount", {"expectedRev": rev(oid), "type": "PERCENT", "value": "5", "confirm": True})
    assert r.status_code == 403, r.text
    assert order_row(oid)[0] is None


def test_office_request_then_admin_approval_authorises_it_and_notifies_both_sides(client, world, flow_on):
    set_default(world, None, 0)
    oid = confirmed_order(client, world)
    prepare(world, oid)
    r = post(client, world, "office", f"/orders/{oid}/discount/request", {"expectedRev": rev(oid), "type": "PERCENT", "value": "10", "reason": "bulk buyer"})
    assert r.status_code == 200, r.text
    rid = r.json()["discountRequestId"]
    assert order_row(oid)[0] is None                                                            # a request authorises nothing
    refused(world, "office", "select order_generate_invoice(:o, :r, null)", "55000", o=oid, r=rev(oid))      # and blocks the invoice while undecided
    assert osql("select count(*) from notifications where dedupe_key = :k", k=f"discount-requested:{rid}")[0][0] >= 1
    d = post(client, world, "admin", f"/orders/discount-requests/{rid}/decide", {"approve": True, "note": "ok"})
    assert d.status_code == 200 and d.json()["result"] == "APPROVED", d.text
    typ, amt, final, *_ = order_row(oid)
    assert typ == "PERCENT" and amt > 0 and final is not None
    assert osql("select count(*) from notifications where dedupe_key = :k", k=f"discount-approved:{rid}")[0][0] == 1
    generate(world, oid)
    assert osql("select count(*) from invoices where order_id = :o", o=oid)[0][0] == 1
    again = post(client, world, "admin", f"/orders/discount-requests/{rid}/decide", {"approve": True})
    assert again.status_code in (409, 422), again.text                                          # a decision is made once


def test_a_rejection_needs_a_reason_and_keeps_the_original_authorised_amount(client, world, flow_on):
    set_default(world, "FIXED", 20)
    oid = confirmed_order(client, world)
    prepare(world, oid)
    assert post(client, world, "office", f"/orders/{oid}/discount/apply-default", {"expectedRev": rev(oid)}).status_code == 200
    before = order_row(oid)[:3]
    rid = post(client, world, "office", f"/orders/{oid}/discount/request", {"expectedRev": rev(oid), "type": "PERCENT", "value": "30"}).json()["discountRequestId"]
    assert post(client, world, "admin", f"/orders/discount-requests/{rid}/decide", {"approve": False}).status_code in (400, 409, 422)    # no reason
    r = post(client, world, "admin", f"/orders/discount-requests/{rid}/decide", {"approve": False, "note": "margin too thin"})
    assert r.status_code == 200 and r.json()["result"] == "REJECTED", r.text
    assert order_row(oid)[:3] == before
    assert osql("select status, decision_note from order_discount_requests where id = :r", r=rid)[0] == ("REJECTED", "margin too thin")
    assert osql("select count(*) from notifications where dedupe_key = :k", k=f"discount-rejected:{rid}")[0][0] == 1
    generate(world, oid)                                                                        # a rejected request no longer blocks the invoice


def test_only_an_administrator_decides_and_only_office_requests(client, world, flow_on):
    set_default(world, None, 0)
    oid = confirmed_order(client, world)
    prepare(world, oid)
    rid = post(client, world, "office", f"/orders/{oid}/discount/request", {"expectedRev": rev(oid), "type": "FIXED", "value": "5"}).json()["discountRequestId"]
    for who in ("office", "salesman", "cust_user1"):
        assert post(client, world, who, f"/orders/discount-requests/{rid}/decide", {"approve": True}).status_code == 403
    for who in ("salesman", "cust_user1"):
        assert post(client, world, who, f"/orders/{oid}/discount/request", {"expectedRev": rev(oid), "type": "FIXED", "value": "5"}).status_code == 403
        assert get(client, world, who, "/orders/discount-requests").status_code == 403
    refused(world, "admin", "select order_discount_request(:o, 'FIXED', 5, null, :r)", "42501", o=oid, r=rev(oid))     # an admin applies directly instead
    assert osql("select status from order_discount_requests where id = :r", r=rid)[0][0] == "PENDING"


def test_a_newer_request_supersedes_the_older_and_a_changed_order_makes_one_stale(client, world, flow_on):
    set_default(world, None, 0)
    oid = confirmed_order(client, world, cases=3)
    prepare(world, oid)
    first = post(client, world, "office", f"/orders/{oid}/discount/request", {"expectedRev": rev(oid), "type": "PERCENT", "value": "5"}).json()["discountRequestId"]
    second = post(client, world, "office", f"/orders/{oid}/discount/request", {"expectedRev": rev(oid), "type": "PERCENT", "value": "8"}).json()["discountRequestId"]
    assert osql("select status from order_discount_requests where id = :r", r=first)[0][0] == "SUPERSEDED"
    assert osql("select count(*) from order_discount_requests where order_id = :o and status = 'PENDING'", o=oid)[0][0] == 1
    osql("update orders set billing_rev = billing_rev + 1 where id = :o", o=oid)                      # the order moved on after the request was made
    r = post(client, world, "admin", f"/orders/discount-requests/{second}/decide", {"approve": True})
    assert r.status_code == 200 and r.json()["result"] == "STALE", r.text
    assert order_row(oid)[0] is None


def test_an_issued_invoice_keeps_its_discount_whatever_happens_to_requests_afterwards(client, world, flow_on):
    set_default(world, None, 0)
    oid = confirmed_order(client, world)
    prepare(world, oid)
    rid = post(client, world, "office", f"/orders/{oid}/discount/request", {"expectedRev": rev(oid), "type": "PERCENT", "value": "10"}).json()["discountRequestId"]
    assert post(client, world, "admin", f"/orders/discount-requests/{rid}/decide", {"approve": True}).status_code == 200
    assert client.put(f"{API}/agency/profile", headers=H(client, world, "admin"), json=PROFILE).status_code == 200
    inv = generate(world, oid)
    assert post(client, world, "office", f"/invoices/{inv}/issue").status_code == 200
    amount = order_row(oid)[1]
    r = post(client, world, "office", f"/orders/{oid}/discount/request", {"expectedRev": rev(oid), "type": "PERCENT", "value": "50"})
    assert r.status_code in (409, 422), r.text                                                  # the order is locked once an invoice exists
    assert order_row(oid)[1] == amount
    admin_list = get(client, world, "admin", "/orders/discount-requests", orderId=oid)
    assert admin_list.status_code == 200 and len(admin_list.json()) == 1


def test_the_whole_feature_is_off_while_the_flag_is_off(client, world):
    r = post(client, world, "admin", "/orders/00000000-0000-0000-0000-000000000001/discount/apply-default", {"expectedRev": 0})
    assert r.status_code in (404, 409), r.text
