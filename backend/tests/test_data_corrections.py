"""17 Nov 2026 production corrections: permanent removal of [DEMO] customers (migration 0023) and the Bisleri 2L price reclassification."""
import uuid
from decimal import Decimal

import pytest
from sqlalchemy import text
from sqlalchemy.exc import DBAPIError

from app.data_corrections import fix_bisleri_2l_price, plan_demo_purge, purge_demo_customers
from tests.conftest import PW_HASH, app_conn, osql, run


@pytest.fixture(autouse=True)
def _leave_no_demo_rows_behind(world):
    """Deliberately blocked rows cannot be deleted (orders/wallets are protected), so rename them for the tests that follow in the shared database."""
    yield
    osql("update products set name = 'Test leftover ' || id, product_code = 'TL-' || substr(id::text, 1, 12) where name = 'Bisleri 2L'")
    osql("update users set full_name = 'Test leftover' where full_name like '[DEMO]%'")
    osql("update customers set shop_name = 'Test leftover ' || id, owner_name = 'Test leftover' where shop_name like '[DEMO]%' or owner_name like '[DEMO]%'")


def _demo(world, *, shop="[DEMO] Customer Shop", owner="[DEMO] Owner", login="[DEMO] Customer", wallet=False, order_total=None, audit_actor=False):
    s = uuid.uuid4().hex[:8]
    uid = osql("insert into users (full_name, phone, password_hash, role) values (:n, :p, :h, 'CUSTOMER') returning id", n=f"{login} {s}", p="0" + s.translate(str.maketrans("abcdef", "123456"))[:9].ljust(9, "0"), h=PW_HASH)[0][0]
    cid = osql("insert into customers (user_id, shop_name, owner_name, address, city, postal_code, phone) values (:u, :n, :o, 'DEMO - not a real address', 'Demo City', '000000', '0000000000') returning id",
               u=uid, n=f"{shop} {s}", o=f"{owner} {s}")[0][0]
    route = osql("select id from routes limit 1")[0][0]
    osql("insert into customer_route_assignments (customer_id, route_id, effective_from) values (:c, :r, current_date - 1)", c=cid, r=route)
    if wallet:
        osql("insert into wallet_accounts (customer_id) values (:c)", c=cid)
    if order_total is not None:
        osql("insert into orders (customer_id, order_type, status, order_number, client_key, created_by, subtotal, tax_total, discount_total, grand_total) "
             "values (:c, 'CUSTOMER_ORDER', 'SUBMITTED', :n, :k, :u, :t, 0, 0, :t)", c=cid, n="ORD-T-" + s, k="k" + s, u=uid, t=order_total)
    if audit_actor:
        osql("insert into audit_logs (actor_user_id, action, entity_type) values (:u, 'auth.login', 'user')", u=uid)
    return uid, cid


def _purge(world, cid):
    with app_conn(**world.admin_ctx(), commit=True) as c:
        return run(c, "select purge_demo_customer(:c, :a)", c=cid, a=world.admin)[0][0]


def test_purge_removes_the_demo_customer_its_zero_value_order_route_link_and_login(world):
    uid, cid = _demo(world, order_total=0)
    out = _purge(world, cid)
    assert out["customer"] == "deleted" and out["login_account"] == "deleted" and out["orders"] == 1 and out["route_assignments"] == 1
    assert osql("select count(*) from customers where id = :c", c=cid)[0][0] == 0
    assert osql("select count(*) from users where id = :u", u=uid)[0][0] == 0
    assert osql("select count(*) from orders where customer_id = :c", c=cid)[0][0] == 0
    assert osql("select count(*) from customer_route_assignments where customer_id = :c", c=cid)[0][0] == 0
    assert osql("select count(*) from audit_logs where entity_id = :c and action = 'customers.delete'", c=cid)[0][0] >= 1   # history of the removal stays


def test_purge_removes_a_never_issued_draft_invoice_with_its_version_and_items(world):
    uid, cid = _demo(world, order_total=0)
    inv = osql("insert into invoices (invoice_number, status, issued_at, customer_id, created_by) values (null, 'DRAFT', null, :c, :u) returning id", c=cid, u=world.admin)[0][0]
    ver = osql("insert into invoice_versions (invoice_id, version_number, subtotal, grand_total, created_by) values (:i, 1, 0, 0, :u) returning id", i=inv, u=world.admin)[0][0]
    osql("insert into invoice_items (invoice_version_id, product_id, product_name_snapshot, quantity_pieces, unit_price, line_total) values (:v, :p, 'Sample', 1, 0, 0)", v=ver, p=world.product)
    osql("update invoices set current_version_id = :v where id = :i", v=ver, i=inv)
    out = _purge(world, cid)
    assert out["invoices"] == 1 and out["invoice_versions"] == 1 and out["invoice_items"] == 1
    assert osql("select count(*) from invoices where id = :i", i=inv)[0][0] == 0
    # the protection triggers are back in force afterwards
    keep = osql("insert into invoices (invoice_number, status, issued_at, customer_id, created_by) values (null, 'DRAFT', null, :c, :u) returning id", c=world.cust1, u=world.admin)[0][0]
    with pytest.raises(DBAPIError):
        osql("delete from invoices where id = :i", i=keep)


def test_a_login_named_in_append_only_audit_history_is_anonymised_not_deleted(world):
    uid, cid = _demo(world, audit_actor=True)
    out = _purge(world, cid)
    assert out["login_account"].startswith("anonymised")
    name, status, email = osql("select full_name, status::text, email from users where id = :u", u=uid)[0]
    assert name == "[REMOVED] demo account" and status == "INACTIVE" and email is None
    assert osql("select count(*) from customers where id = :c", c=cid)[0][0] == 0
    assert osql("select count(*) from audit_logs where actor_user_id = :u", u=uid)[0][0] == 1                       # the audit row is untouched
    assert osql("select password_hash from users where id = :u", u=uid)[0][0] == "!removed-demo-account"            # nothing can sign in with it


def test_a_genuine_customer_is_refused_and_left_untouched(world):
    with pytest.raises(DBAPIError, match="not demonstration data"):
        _purge(world, world.cust1)
    assert osql("select count(*) from customers where id = :c", c=world.cust1)[0][0] == 1


def test_a_customer_marked_demo_only_in_part_is_refused(world):
    _, cid = _demo(world, owner="Real Owner")
    with pytest.raises(DBAPIError, match="not demonstration data"):
        _purge(world, cid)
    _, cid2 = _demo(world, login="Real Login")
    with pytest.raises(DBAPIError, match="not demonstration data"):
        _purge(world, cid2)


def test_real_business_records_block_the_purge(world):
    _, with_wallet = _demo(world, wallet=True)
    with pytest.raises(DBAPIError, match="referenced by"):
        _purge(world, with_wallet)
    _, with_value = _demo(world, order_total=50)
    with pytest.raises(DBAPIError, match="real order"):
        _purge(world, with_value)
    assert osql("select count(*) from customers where id in (:a, :b)", a=with_wallet, b=with_value)[0][0] == 2


def test_only_an_administrator_can_purge(world):
    _, cid = _demo(world)
    with pytest.raises(DBAPIError):
        with app_conn(user_id=world.office, role="OFFICE_STAFF", commit=True) as c:
            run(c, "select purge_demo_customer(:c, :a)", c=cid, a=world.office)
    assert osql("select count(*) from customers where id = :c", c=cid)[0][0] == 1


def test_plan_lists_targets_and_blocks_on_ambiguous_customers(world):
    _, demo = _demo(world, audit_actor=True)
    _, partial = _demo(world, owner="Real Owner")
    with app_conn(**world.admin_ctx(), commit=False) as c:
        plan = plan_demo_purge(c)
        assert str(demo) in {t["id"] for t in plan["targets"]} and str(partial) in {a["id"] for a in plan["ambiguous"]}
        t = next(t for t in plan["targets"] if t["id"] == str(demo))
        assert "anonymise" in t["planned"] and t["dependents"]["route_assignments"] == "1"
        with pytest.raises(RuntimeError, match="partly marked"):
            purge_demo_customers(c, world.admin)


def test_purge_all_demo_customers_leaves_genuine_ones_exactly_as_they_were(world):
    before = osql("select id, shop_name, status::text from customers where shop_name not like '[DEMO]%' order by id")
    _, a = _demo(world, order_total=0)
    _, b = _demo(world, audit_actor=True)
    with app_conn(**world.admin_ctx(), commit=False) as c:
        # earlier tests in this shared database leave deliberately blocked demo rows; set them aside inside this rolled-back transaction
        c.execute(text("update users set full_name = 'Set aside' where id in (select user_id from customers where shop_name like '[DEMO]%' and id not in (:a, :b))"), {"a": a, "b": b})
        c.execute(text("update customers set shop_name = 'Set aside ' || id, owner_name = 'Set aside' where shop_name like '[DEMO]%' and id not in (:a, :b)"), {"a": a, "b": b})
        out = purge_demo_customers(c, world.admin)
        assert out["removed"] == 2 and out["demo_customers_remaining"] == 0
        assert out["genuine_customers_before"] == out["genuine_customers_after"]
    after = osql("select id, shop_name, status::text from customers where shop_name not like '[DEMO]%' order by id")
    assert [tuple(r) for r in before] == [tuple(r) for r in after]


def _bisleri(world, *, retailer=None, distributor="220.00"):
    pid = world.new_product(approved=False, per_case=9)
    osql("update products set product_code = 'BIS-2L', name = 'Bisleri 2L' where id = :p", p=pid)
    osql("update product_prices set piece_mrp = 30, pieces_per_case = 9, full_case_price = cast(:r as numeric), piece_price = case when cast(:r as numeric) is null then null else round(cast(:r as numeric) / 9, 4) end, "
         "distributor_case_price = cast(:d as numeric) where product_id = :p", p=pid, r=retailer, d=distributor)
    return pid


def test_bisleri_2l_220_moves_from_distributor_cost_to_retailer_price_and_stays_pending(world):
    osql("update products set product_code = 'OLD-' || substr(id::text, 1, 8) where product_code = 'BIS-2L'")
    pid = _bisleri(world)
    with app_conn(**world.admin_ctx(), commit=True) as c:
        dry = fix_bisleri_2l_price(c, world.admin, apply=False)
        assert dry["before"]["distributor_case_price"] == "220.00" and dry["before"]["retailer_case_price"] is None and dry["after"]["retailer_case_price"] == "220.00"
        assert osql("select distributor_case_price from product_prices where product_id = :p", p=pid)[0][0] == Decimal("220.00")     # a dry run changes nothing
        out = fix_bisleri_2l_price(c, world.admin)
        assert out["already_corrected"] == 0 and out["before"]["case_mrp"] == out["after"]["case_mrp"] == "270.00"
    row = osql("select full_case_price, piece_price, distributor_case_price, piece_mrp, pieces_per_case, approval_status::text from product_prices where product_id = :p", p=pid)[0]
    assert tuple(row) == (Decimal("220.00"), Decimal("24.4444"), None, Decimal("30.00"), 9, "PENDING")      # still PENDING: an administrator approves it
    assert osql("select count(*) from audit_logs where action = 'price.reclassified' and entity_id = :p", p=pid)[0][0] == 1
    with app_conn(**world.admin_ctx(), commit=True) as c:
        assert fix_bisleri_2l_price(c, world.admin)["already_corrected"] == 1                              # idempotent
    osql("update products set product_code = 'DONE-' || substr(id::text, 1, 8) where id = :p", p=pid)


def test_bisleri_fix_refuses_an_unexpected_price_row(world):
    osql("update products set product_code = 'OLD-' || substr(id::text, 1, 8) where product_code = 'BIS-2L'")
    pid = _bisleri(world, distributor="190.00")
    with app_conn(**world.admin_ctx(), commit=False) as c:
        with pytest.raises(RuntimeError, match="not in the expected state"):
            fix_bisleri_2l_price(c, world.admin)
    osql("update products set product_code = 'DONE-' || substr(id::text, 1, 8) where id = :p", p=pid)
