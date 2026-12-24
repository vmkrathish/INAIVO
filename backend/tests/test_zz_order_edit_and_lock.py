"""E1: every role creates orders; a submitted order can be edited by staff; an approved one cannot be changed by anyone. Test database only."""
import uuid
from decimal import Decimal
from pathlib import Path

import pytest

from tests.conftest import _run_sql, osql
from tests.test_zz_order_approval_discount import approve, submitted
from tests.test_zz_p1_order_preparation_api import get, line, post
from tests.test_zz_p1_order_preparation_db import API, PROFILE, H, flow_on  # noqa: F401  (flow_on is a fixture)


def put(client, world, who, path, body):
    return client.put(f"{API}{path}", headers=H(client, world, who), json=body)


def edit(client, world, who, o, qty, **extra):
    item = get(client, world, "office", f"/orders/{o['id']}").json()["items"][0]["id"]
    return put(client, world, who, f"/orders/{o['id']}", {"items": [{"itemId": item, "quantity": qty}], "expectedRev": o["billingRev"], **extra})


def rows_of(oid):
    return osql("select id, packaging_option_id, ordered_quantity, quantity_pieces, unit_price, line_total from order_items where order_id = :o order by id", o=oid)


def test_all_four_roles_create_orders_and_customers_see_only_their_own(client, world, flow_on):
    world.stock(world.product, 500)
    body = {"items": [line(world.product, qty=1)]}
    made = {}
    for who in ("admin", "office", "salesman"):
        r = post(client, world, who, "/orders", {**body, "customerId": str(world.cust1)}, key=uuid.uuid4().hex)
        assert r.status_code == 201, (who, r.text)
        made[who] = r.json()["id"]
    r = post(client, world, "cust_user1", "/orders", body, key=uuid.uuid4().hex)
    assert r.status_code == 201, r.text
    made["customer"] = r.json()["id"]
    for who in ("admin", "office"):
        ids = {x["id"] for x in get(client, world, who, "/orders", limit=200).json()["items"]}
        assert set(made.values()) <= ids
    other = {x["id"] for x in get(client, world, "cust_user2", "/orders", limit=200).json()["items"]}
    assert not other & set(made.values())
    assert get(client, world, "cust_user2", f"/orders/{made['customer']}").status_code == 404


def test_staff_edit_a_submitted_order_and_the_server_recalculates(client, world, flow_on):
    o = submitted(client, world, cases=2)
    unit = Decimal(str(o["grandTotal"])) / 2
    r = edit(client, world, "office", o, 3, notes="ring the bell", staffNote="checked by phone")
    assert r.status_code == 200, r.text
    d = r.json()
    assert d["status"] == "SUBMITTED" and Decimal(str(d["grandTotal"])) == unit * 3 and d["notes"] == "ring the bell" and d["staffNote"] == "checked by phone"
    assert edit(client, world, "office", o, 4).status_code == 409      # stale revision
    assert edit(client, world, "salesman", d, 1).status_code == 403
    assert edit(client, world, "cust_user1", d, 1).status_code == 403
    assert osql("select count(*) from audit_logs where action = 'order.edited' and entity_id = :o", o=o["id"])[0][0] == 1


def test_an_approved_order_cannot_be_changed_by_anyone_but_can_still_be_invoiced(client, world, flow_on):
    assert client.put(f"{API}/agency/profile", headers=H(client, world, "admin"), json=PROFILE).status_code == 200
    o = submitted(client, world)
    d = approve(client, world, "admin", o["id"], "FIXED", 100).json()
    assert d["lockedAt"] and not d["editable"]
    for who in ("admin", "office"):
        assert edit(client, world, who, d, 1).status_code >= 400
    rev = d["billingRev"]
    assert put(client, world, "admin", f"/orders/{o['id']}/discount", {"type": "FIXED", "value": 1, "expectedRev": rev}).status_code >= 400
    item = d["items"][0]["id"]
    assert put(client, world, "admin", f"/orders/{o['id']}/preparation", {"lines": [{"itemId": item, "preparedPieces": 1}], "expectedRev": rev}).status_code >= 400
    for sql in ("update orders set final_amount = 1 where id = :o", "update orders set notes = 'x' where id = :o", "update order_items set line_total = 0 where order_id = :o",
                "delete from order_items where order_id = :o"):
        with pytest.raises(Exception, match="approved and cannot be changed|never deleted"):      # even the database owner is stopped
            osql(sql, o=o["id"])
    inv = post(client, world, "office", f"/orders/{o['id']}/issue-invoice", {"expectedRev": rev})
    assert inv.status_code == 200, inv.text
    total = osql("select v.grand_total from invoices i join invoice_versions v on v.id = i.current_version_id where i.order_id = :o", o=o["id"])[0][0]
    assert Decimal(total) == Decimal(str(d["finalAmount"]))


def test_an_approved_order_is_corrected_by_cancel_and_replace(client, world, flow_on):
    o = submitted(client, world)
    assert approve(client, world, "admin", o["id"]).status_code == 200
    r = post(client, world, "office", f"/orders/{o['id']}/replace", {"reason": "wrong quantity"})
    assert r.status_code == 201, r.text
    n = r.json()
    assert n["status"] == "SUBMITTED" and n["editable"] and n["replacesOrderNumber"] == o["orderNumber"]
    old = get(client, world, "admin", f"/orders/{o['id']}").json()
    assert old["status"] == "CANCELLED" and old["replacedByOrderNumber"] == n["orderNumber"]
    assert post(client, world, "office", f"/orders/{o['id']}/replace", {"reason": "again please"}).status_code == 409


def test_editing_keeps_the_agreed_price_and_unit_and_records_removed_lines(client, world, flow_on):
    o = submitted(client, world, cases=2)
    before = rows_of(o["id"])
    osql("""do $$ declare r product_prices%rowtype; begin select * into r from product_prices where product_id = '""" + str(world.product) + """' and effective_to is null limit 1;
             update product_prices set effective_to = now() - interval '1 second' where id = r.id;
             r.id := gen_random_uuid(); r.full_case_price := r.full_case_price * 2; r.piece_price := r.piece_price * 2; r.piece_mrp := null;
             r.effective_from := now() - interval '1 second'; r.effective_to := null; insert into product_prices values (r.*); end $$""")
    r = edit(client, world, "office", o, 2, notes="note only")      # nothing about the line changes
    assert r.status_code == 200, r.text
    assert rows_of(o["id"]) == before
    d = r.json()
    preview = post(client, world, "office", f"/orders/{o['id']}/edit-preview", {"items": [{"itemId": d["items"][0]["id"], "quantity": 3}], "expectedRev": d["billingRev"]})
    assert preview.status_code == 200, preview.text
    assert [c["kind"] for c in preview.json()["changes"]] == ["QUANTITY"] and rows_of(o["id"]) == before      # a preview writes nothing
    three = edit(client, world, "office", d, 3).json()
    assert rows_of(o["id"])[0][4] == before[0][4] and Decimal(str(three["grandTotal"])) == Decimal(before[0][5]) * 3 / 2
    assert any("Changed" in e for h in three["editHistory"] for e in h["entries"])


def test_orders_approved_before_the_migration_are_locked_and_still_invoiced_at_the_agreed_price(client, world, flow_on):
    assert client.put(f"{API}/agency/profile", headers=H(client, world, "admin"), json=PROFILE).status_code == 200
    proposed = Path(__file__).resolve().parents[1] / "alembic" / "proposed"
    o = submitted(client, world)
    _run_sql((proposed / "E1_order_edit_and_lock.down.sql").read_text())
    try:
        osql("update orders set status = 'CONFIRMED', confirmed_at = now() where id = :o returning id", o=o["id"])
    finally:
        _run_sql((proposed / "E1_order_edit_and_lock.up.sql").read_text())
    assert osql("select locked_at is not null, preparation_status from orders where id = :o", o=o["id"])[0] == (True, None)
    with pytest.raises(Exception, match="approved and cannot be changed"):
        osql("update orders set notes = 'x' where id = :o returning id", o=o["id"])
    first = post(client, world, "office", f"/orders/{o['id']}/issue-invoice", {"expectedRev": 0})
    assert first.status_code == 200, first.text
    assert post(client, world, "office", f"/orders/{o['id']}/issue-invoice", {"expectedRev": 0}).status_code == 200
    rows = osql("select v.grand_total from invoices i join invoice_versions v on v.id = i.current_version_id where i.order_id = :o", o=o["id"])
    assert len(rows) == 1 and Decimal(rows[0][0]) == Decimal(str(o["grandTotal"]))
