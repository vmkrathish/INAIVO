"""P1 pre-commit gate: the order-invoicing gate must not be openable by ordinary application SQL.
The first version of the gate trusted a transaction setting (`inaivo.p1_invoice`) that ANY session can set. These tests attack the gate as the real runtime role (`inaivo_app`),
with the feature flag OFF (after an order was prepared) and ON. Test database only."""
import json
import uuid

import pytest
from sqlalchemy.exc import DBAPIError

from tests.conftest import app_conn, osql, run
from tests.test_zz_p1_order_preparation_db import (call, confirmed_order, ctx, discount, flow_on, generate, prepare, rev, state, unit)  # noqa: F401  (fixtures)


def invoices_for(oid):
    return osql("select count(*) from invoices where order_id = :o", o=oid)[0][0]


def attack(world, who, oid, sql, **p):
    """One transaction as the runtime role: forge the old setting (and a few look-alikes), then run the statement. Returns the SQLSTATE, or None if it succeeded (the bypass worked)."""
    u, r = ctx(world, who)
    try:
        with app_conn(user_id=u, role=r, commit=True) as c:
            for key in ("inaivo.p1_invoice", "inaivo.p1_permit", "inaivo.p1_down_force"):
                run(c, "select set_config(:k, :v, true)", k=key, v=str(oid))
            run(c, sql, o=oid, **p)
        return None
    except DBAPIError as e:
        return state(e)


def cust_of(oid):
    return osql("select customer_id from orders where id = :o", o=oid)[0][0]


def test_the_runtime_role_cannot_read_or_write_the_permit_table_or_the_internal_functions(client, world, flow_on):
    oid = confirmed_order(client, world, cases=2)
    for sql in ("select count(*) from p1_invoice_permit", "insert into p1_invoice_permit (order_id, txid) values (:o, 1)", "delete from p1_invoice_permit"):
        assert attack(world, "admin", oid, sql) == "42501", sql
    for sql in ("select p1_invoice_lines(:o)", "select p1_lock_order(:o, 0)", "select p1_issue_permit(:o)"):
        assert attack(world, "admin", oid, sql) in ("42501", "42883"), sql   # not granted (or not even visible)


@pytest.mark.parametrize("flag", ["on", "off_after_prepared"])
def test_forged_setting_cannot_open_the_gate_with_invoice_create_draft(client, world, flow_on, flag):
    oid = confirmed_order(client, world, cases=2)
    if flag == "off_after_prepared":
        prepare(world, oid)                                    # the order is now in the flow ...
        osql("delete from app_settings where setting_key = 'orders.preparation_flow'")   # ... and the flag is switched OFF again
    for who in ("office", "admin"):
        code = attack(world, who, oid, "select invoice_create_draft(:c, :o, null, null, null, null)", c=cust_of(oid))
        assert code == "55000", (flag, who, code)
    assert invoices_for(oid) == 0


@pytest.mark.parametrize("flag", ["on", "off_after_prepared"])
def test_forged_setting_cannot_repoint_a_manual_draft_at_an_order(client, world, flow_on, flag):
    oid = confirmed_order(client, world, cases=2)
    cust = cust_of(oid)
    line = {"product_id": str(world.product), "packaging_option_id": unit(world.product, "CASE"), "quantity_pieces": 9, "rate_per_case": "300.00", "line_type": "ORDERED"}
    mid = call(world, "office", "select invoice_create_draft(:c, null, :k, cast(:l as jsonb), null, null)", c=cust, k=uuid.uuid4().hex, l=json.dumps([line]))[0][0]
    if flag == "off_after_prepared":
        prepare(world, oid)
        osql("delete from app_settings where setting_key = 'orders.preparation_flow'")
    code = attack(world, "office", oid, "update invoices set order_id = :o where id = :i", i=mid)
    assert code == "55000", (flag, code)
    assert osql("select order_id from invoices where id = :i", i=mid)[0][0] is None


def test_the_old_legacy_path_is_still_open_for_orders_outside_the_flow_while_the_flag_is_off(client, world):
    """With the flag OFF and an order that never entered preparation, nothing is changed: the forged setting is irrelevant because no gate applies."""
    oid = confirmed_order(client, world, cases=2)
    assert attack(world, "office", oid, "select invoice_create_draft(:c, :o, null, null, null, null)", c=cust_of(oid)) is None
    assert invoices_for(oid) == 1


def test_the_real_path_still_works_and_leaves_no_permit_behind(client, world, flow_on):
    oid = confirmed_order(client, world, cases=2)
    prepare(world, oid)
    discount(world, oid, None, 0, None)
    inv = generate(world, oid)
    assert invoices_for(oid) == 1 and inv
    assert osql("select count(*) from p1_invoice_permit")[0][0] == 0           # the permit lives for one statement of one transaction
    oid2 = confirmed_order(client, world, cases=1)
    prepare(world, oid2)
    discount(world, oid2, "PERCENT", 5)
    assert generate(world, oid2)
    # a later transaction cannot reuse anything: invoice_create_draft only returns the invoice the order already has, and never creates a second one
    before = invoices_for(oid2)
    attack(world, "office", oid2, "select invoice_create_draft(:c, :o, null, null, null, null)", c=cust_of(oid2))
    assert invoices_for(oid2) == before == 1


def test_manual_invoices_are_untouched_with_the_flag_on_and_off(client, world, flow_on):
    oid = confirmed_order(client, world, cases=2)
    cust = cust_of(oid)
    line = {"product_id": str(world.product), "packaging_option_id": unit(world.product, "CASE"), "quantity_pieces": 9, "rate_per_case": "300.00", "line_type": "ORDERED"}
    for _ in range(2):
        mid = call(world, "office", "select invoice_create_draft(:c, null, :k, cast(:l as jsonb), null, null)", c=cust, k=uuid.uuid4().hex, l=json.dumps([line]))[0][0]
        assert osql("select order_id, source_type from invoices where id = :i", i=mid)[0] == (None, "MANUAL")
        osql("delete from app_settings where setting_key = 'orders.preparation_flow'")   # second round: flag OFF


# ---- discount audit isolation: the internal reason must not be readable by customers or salesmen through ANY table the runtime role can query ------------------------------------

def test_the_internal_discount_reason_is_unreadable_to_customers_and_salesmen_in_every_table(client, world, flow_on):
    oid = confirmed_order(client, world, cases=2)
    prepare(world, oid)
    secret = "SECRET-" + uuid.uuid4().hex[:10]
    discount(world, oid, "PERCENT", 5, reason=secret)
    generate(world, oid)
    # it IS stored for staff ...
    assert call(world, "office", "select count(*) from order_billing_internal where discount_reason = :r", r=secret)[0][0] == 1
    # ... and for nobody else: not in the internal table, not in the audit log, not on the order, the invoice or its versions
    for who in ("salesman", "cust_user1", "cust_user2"):
        for sql in ("select count(*) from order_billing_internal",
                    "select count(*) from audit_logs where after_data::text like '%' || :r || '%' or before_data::text like '%' || :r || '%'",
                    "select count(*) from orders where to_jsonb(orders)::text like '%' || :r || '%'",
                    "select count(*) from invoices where to_jsonb(invoices)::text like '%' || :r || '%'",
                    "select count(*) from invoice_versions where to_jsonb(invoice_versions)::text like '%' || :r || '%'"):
            try:
                n = call(world, who, sql, r=secret)[0][0]
            except DBAPIError as e:
                assert state(e) == "42501", (who, sql, state(e))      # no privilege at all is also isolation
                continue
            assert n == 0, (who, sql, n)
    # the invoice itself never carries the internal reason (even for staff)
    assert osql("select count(*) from invoices where to_jsonb(invoices)::text like '%' || :r || '%'", r=secret)[0][0] == 0
    assert osql("select count(*) from invoice_versions where to_jsonb(invoice_versions)::text like '%' || :r || '%'", r=secret)[0][0] == 0
