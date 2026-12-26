"""Approve with the discount in one step (order schedule). Test database only; the flag is switched on by `flow_on`."""
import uuid
from decimal import ROUND_HALF_UP, Decimal

from tests.conftest import osql
from tests.test_zz_p1_order_preparation_api import get, line, post
from tests.test_zz_p1_order_preparation_db import API, PROFILE, H, flow_on  # noqa: F401  (flow_on is a fixture)


def submitted(client, world, cases=2, customer=None):
    world.stock(world.product, 500)
    r = post(client, world, "office", "/orders", {"customerId": str(customer or world.cust1), "items": [line(world.product, qty=cases)]}, key=uuid.uuid4().hex)
    assert r.status_code == 201, r.text
    return r.json()


def approve(client, world, who, oid, mode="NONE", value=0):
    return post(client, world, who, f"/orders/{oid}/confirm", {"discount": {"mode": mode, "value": value}})


def status_of(oid):
    return osql("select status, billing_rev, preparation_status from orders where id = :o", o=oid)[0]


def test_admin_percentage_and_fixed_discounts_are_saved_at_approval_and_reach_the_invoice_once(client, world, flow_on):
    assert client.put(f"{API}/agency/profile", headers=H(client, world, "admin"), json=PROFILE).status_code == 200
    for mode, value in (("PERCENT", 10), ("FIXED", 50)):
        o = submitted(client, world)
        sub = Decimal(str(o["grandTotal"]))
        off = (sub * 10 / 100) if mode == "PERCENT" else Decimal(50)
        pre = get(client, world, "admin", f"/orders/{o['id']}/approval-preview", type=mode, value=value).json()
        assert Decimal(str(pre["discountAmount"])) == off and pre["stock"][0]["enough"]
        d = approve(client, world, "admin", o["id"], mode, value)
        assert d.status_code == 200, d.text
        d = d.json()
        assert d["status"] == "CONFIRMED" and d["preparationStatus"] == "PREPARED" and d["discountConfirmed"] and d["confirmedByName"] and d["confirmedAt"]
        assert Decimal(str(d["discountAmount"])) == off and Decimal(str(d["finalAmount"])) == Decimal(str(pre["finalAmount"]))
        assert osql("select count(*) from invoices where order_id = :o", o=o["id"])[0][0] == 0      # approving never invoices
        first = post(client, world, "office", f"/orders/{o['id']}/issue-invoice", {"expectedRev": d["billingRev"]})
        assert first.status_code == 200, first.text
        again = post(client, world, "office", f"/orders/{o['id']}/issue-invoice", {"expectedRev": d["billingRev"]})
        assert again.json()["generatedInvoiceId"] == first.json()["generatedInvoiceId"]
        rows = osql("select v.grand_total from invoices i join invoice_versions v on v.id = i.current_version_id where i.order_id = :o", o=o["id"])
        assert len(rows) == 1 and Decimal(rows[0][0]) == Decimal(str(d["finalAmount"]))
        # one order total everywhere: detail and lists (staff and customer) carry the invoiced amount; the placed gross is preserved
        for who in ("admin", "cust_user1"):
            one = get(client, world, who, f"/orders/{o['id']}").json()
            row = next(x for x in get(client, world, who, "/orders", limit=100).json()["items"] if x["id"] == o["id"])
            for seen in (one, row):
                assert Decimal(str(seen["payableAmount"])) == Decimal(rows[0][0]) and Decimal(str(seen["grossAmount"])) == sub, (who, seen)
                assert Decimal(str(seen["grandTotal"])) == sub


def test_office_staff_discount_waits_for_the_administrator_and_the_order_stays_submitted(client, world, flow_on):
    o = submitted(client, world)
    d = approve(client, world, "office", o["id"], "PERCENT", 5)
    assert d.status_code == 200, d.text
    d = d.json()
    assert d["status"] == "SUBMITTED" and d["pendingDiscountRequest"] and d["lockedAt"] is None and d["editable"]
    assert approve(client, world, "office", o["id"]).status_code == 409      # office cannot approve around its own pending request
    done = approve(client, world, "admin", o["id"], "PERCENT", 5)
    assert done.status_code == 200, done.text
    assert done.json()["status"] == "CONFIRMED" and done.json()["lockedAt"] and done.json()["discountConfirmed"]
    assert osql("select status from order_discount_requests where order_id = :o", o=o["id"])[0][0] == "APPROVED"
    plain = approve(client, world, "office", submitted(client, world)["id"])
    assert plain.status_code == 200 and plain.json()["discountConfirmed"] and plain.json()["lockedAt"]


def test_a_refused_approval_changes_nothing(client, world, flow_on):
    o = submitted(client, world)
    before = status_of(o["id"])
    for mode, value in (("PERCENT", 101), ("FIXED", 10_000_000)):
        assert approve(client, world, "admin", o["id"], mode, value).status_code >= 400
        assert get(client, world, "admin", f"/orders/{o['id']}/approval-preview", type=mode, value=value).status_code >= 400
    assert status_of(o["id"]) == before and before[0] == "SUBMITTED"


def test_only_office_and_admin_approve_and_the_schedule_columns_are_staff_only(client, world, flow_on):
    o = submitted(client, world)
    for who in ("salesman", "cust_user1"):
        assert approve(client, world, who, o["id"]).status_code == 403
        assert get(client, world, who, f"/orders/{o['id']}/approval-preview").status_code == 403
    row = next(r for r in get(client, world, "office", "/orders", limit=200).json()["items"] if r["id"] == o["id"])
    assert row["customerPhone"] and row["itemSummary"] and row["confirmedByName"] is None
    mine = next(r for r in get(client, world, "cust_user1", "/orders", limit=200).json()["items"] if r["id"] == o["id"])
    assert "customerPhone" not in mine and "itemSummary" not in mine and "confirmedByName" not in mine


def test_approval_is_refused_when_the_stock_has_gone_to_another_order(client, world, flow_on):
    first = submitted(client, world, cases=40)          # 360 of the 500 pieces; submitting keeps no stock
    r = post(client, world, "office", "/orders", {"customerId": str(world.cust1), "items": [line(world.product, qty=40)]}, key=uuid.uuid4().hex)
    assert r.status_code == 201, r.text
    second = r.json()
    assert approve(client, world, "admin", first["id"]).status_code == 200
    before = status_of(second["id"])
    assert get(client, world, "admin", f"/orders/{second['id']}/approval-preview", type="NONE").json()["stock"][0]["enough"] is False
    assert approve(client, world, "admin", second["id"]).status_code == 409
    assert status_of(second["id"]) == before and before[0] == "SUBMITTED"


def test_without_a_discount_the_payable_amount_is_the_gross_and_a_salesman_list_has_no_money(client, world, flow_on):
    o = submitted(client, world)
    def both():
        return (get(client, world, "admin", f"/orders/{o['id']}").json(), next(x for x in get(client, world, "admin", "/orders", limit=100).json()["items"] if x["id"] == o["id"]))
    for seen in both():      # before approval
        assert Decimal(str(seen["payableAmount"])) == Decimal(str(seen["grossAmount"])) == Decimal(str(o["grandTotal"]))
    assert approve(client, world, "admin", o["id"]).status_code == 200
    for seen in both():      # after approval with no discount
        assert Decimal(str(seen["payableAmount"])) == Decimal(str(seen["grossAmount"])) == Decimal(str(o["grandTotal"]))
    for x in get(client, world, "salesman", "/orders", limit=100).json()["items"]:
        assert not ({"grossAmount", "payableAmount", "finalAmount", "discountAmount", "grandTotal"} & set(x))


def test_a_chosen_discount_of_zero_negative_or_over_the_limit_is_refused_and_client_totals_are_ignored(client, world, flow_on):
    o = submitted(client, world)
    gross, before = Decimal(str(o["grandTotal"])), status_of(o["id"])
    bad = (("PERCENT", 0), ("PERCENT", -5), ("PERCENT", "100.01"), ("PERCENT", "5.555"), ("PERCENT", "abc"), ("PERCENT", "NaN"), ("FIXED", 0), ("FIXED", -1), ("FIXED", str(gross + Decimal("0.01"))))
    for who in ("admin", "office"):
        for mode, value in bad:
            assert approve(client, world, who, o["id"], mode, value).status_code >= 400, (who, mode, value)
            assert get(client, world, who, f"/orders/{o['id']}/approval-preview", type=mode, value=value).status_code >= 400, (who, mode, value)
        r = post(client, world, who, f"/orders/{o['id']}/confirm", {"discount": {"mode": "PERCENT"}})      # a type with no value
        assert r.status_code >= 400, r.text
    assert status_of(o["id"]) == before and before[0] == "SUBMITTED"
    assert osql("select count(*) from order_discount_requests where order_id = :o", o=o["id"])[0][0] == 0
    r = post(client, world, "admin", f"/orders/{o['id']}/confirm", {"discount": {"mode": "PERCENT", "value": 10, "amount": 0, "finalAmount": 1}, "finalAmount": 1})
    if r.status_code == 200:     # extra totals are not an input: the server's own figures are stored
        assert Decimal(str(r.json()["discountAmount"])) == gross / 10 and Decimal(str(r.json()["finalAmount"])) == gross - gross / 10
    else:
        assert status_of(o["id"]) == before


def test_every_preset_the_whole_bill_and_a_custom_value_are_recorded_once(client, world, flow_on):
    for mode, value in (("PERCENT", 5), ("PERCENT", 15), ("PERCENT", 20), ("PERCENT", 25), ("PERCENT", "7.25"), ("PERCENT", 100), ("FIXED", 100), ("FIXED", "12.50"), ("FIXED", None)):
        o = submitted(client, world)
        gross = Decimal(str(o["grandTotal"]))
        value = str(gross) if value is None else value                     # a fixed discount equal to the bill
        off = (gross * Decimal(str(value)) / 100).quantize(Decimal("0.01"), rounding=ROUND_HALF_UP) if mode == "PERCENT" else Decimal(str(value))
        d = approve(client, world, "admin", o["id"], mode, value)
        assert d.status_code == 200, (mode, value, d.text)
        d = d.json()
        assert Decimal(str(d["discountAmount"])) == off and Decimal(str(d["finalAmount"])) == (gross - off).quantize(Decimal("1"), rounding=ROUND_HALF_UP)
        assert Decimal(str(d["grandTotal"])) == gross and d["confirmedByName"] and d["confirmedAt"]
        assert approve(client, world, "admin", o["id"], mode, value).status_code == 409      # approving again never discounts twice
        assert Decimal(str(get(client, world, "admin", f"/orders/{o['id']}").json()["discountAmount"])) == off
