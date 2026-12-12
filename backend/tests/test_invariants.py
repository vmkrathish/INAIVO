"""Business invariants enforced by the database itself, exercised as the restricted runtime role."""
import threading
import uuid

import pytest
from sqlalchemy.exc import DBAPIError

from tests.conftest import app_conn, osql, run

E = DBAPIError


def admin(w):
    return dict(user_id=w.admin, role="ADMIN")


def office(w):
    return dict(user_id=w.office, role="OFFICE_STAFF")


def customer(w, n=1):
    return dict(user_id=getattr(w, f"cust_user{n}"), role="CUSTOMER")


def new_order(c, w, cust=None, status="SUBMITTED"):
    return run(c, "insert into orders (order_number, customer_id, created_by, subtotal, grand_total, status) values (:n, :c, :u, 100, 100, :s) returning id",
               n="ORD-" + uuid.uuid4().hex[:10], c=cust or w.cust1, u=w.admin, s=status)[0][0]


# ---- agency, packaging, pricing -----------------------------------------------------------------------------------------------
def test_agency_profile_is_a_single_undeletable_row(world):
    ins = ("insert into agency_profile (id, legal_name, display_name, address_line1, city, state, postal_code, phone, email) "
           "values (:i, 'Test Legal', 'Test', '1 Test St', 'City', 'State', '600001', '9000000000', 'a@example.com')")
    osql(ins + " on conflict (id) do nothing", i=1)  # the one row (it may already exist from an earlier test)
    with app_conn(**admin(world)) as c:
        with pytest.raises(E, match="duplicate key"):
            run(c, ins, i=1)
    with app_conn(**admin(world)) as c:
        with pytest.raises(E, match="check"):
            run(c, ins, i=2)
    with app_conn(**admin(world)) as c:
        with pytest.raises(E, match="permission denied"):
            run(c, "delete from agency_profile")
    with pytest.raises(E, match="never deleted"):  # and the owner is stopped by a trigger
        osql("delete from agency_profile")
    assert osql("select count(*) from agency_profile")[0][0] == 1


def test_packaging_rules(world):
    cat = osql("select id from categories limit 1")[0][0]
    with app_conn(**admin(world)) as c:
        pid = run(c, "insert into products (product_code, name, category_id, created_by) values ('PK-1', 'x', :cat, :u) returning id", cat=cat, u=world.admin)[0][0]
        run(c, "insert into product_packaging_options (product_id, unit_code, display_name, piece_quantity) values (:p, 'CASE', 'Case', 9), (:p, 'HALF_CASE', 'Half', 5), (:p, 'QUARTER_CASE', 'Quarter', 3), (:p, 'PIECE', 'Piece', 1)", p=pid)
        c.exec_driver_sql("set constraints all immediate")  # 9 / 5 / 3 / 1 is valid
        with pytest.raises(E, match="check"):
            run(c, "insert into product_packaging_options (product_id, unit_code, display_name, piece_quantity) values (:p, 'PIECE', 'Piece again', 2)", p=pid)
    with app_conn(**admin(world)) as c:
        pid = run(c, "insert into products (product_code, name, category_id, created_by) values ('PK-2', 'x', :cat, :u) returning id", cat=cat, u=world.admin)[0][0]
        run(c, "insert into product_packaging_options (product_id, unit_code, display_name, piece_quantity) values (:p, 'CASE', 'Case', 9), (:p, 'HALF_CASE', 'Half', 9)", p=pid)
        with pytest.raises(E, match="half case"):
            c.exec_driver_sql("set constraints all immediate")


def test_pending_prices_never_apply_and_approval_keeps_the_old_price_until_the_new_one_starts(world):
    with app_conn(**admin(world), commit=True) as c:
        new = run(c, "insert into product_prices (product_id, full_case_price, piece_price, effective_from, created_by) values (:p, 360, 40, now() + interval '1 hour', :u) returning id",
                  p=world.product, u=world.admin)[0][0]
    with app_conn(**customer(world)) as c:  # the customer catalogue still shows only the approved, current price
        seen = run(c, "select full_case_price from product_prices where product_id = :p", p=world.product)
        assert [float(r[0]) for r in seen] == [300.0]
    with app_conn(**office(world)) as c:
        with pytest.raises(E, match="administrator approval required"):
            run(c, "select approve_price(:i, :u, true)", i=new, u=world.office)
    with app_conn(**admin(world), commit=True) as c:
        run(c, "select approve_price(:i, :u, true)", i=new, u=world.admin)
    rows = osql("select full_case_price, effective_to is not null from product_prices where product_id = :p order by effective_from", p=world.product)
    assert [(float(r[0]), r[1]) for r in rows] == [(300.0, True), (360.0, False)]  # history kept; old price closed when the new one starts
    with app_conn(**admin(world)) as c:
        with pytest.raises(E):  # an overlapping approved price is impossible
            run(c, "insert into product_prices (product_id, full_case_price, piece_price, effective_from, approval_status, approved_by, approved_at, created_by) "
                   "values (:p, 1, 1, now() + interval '2 hours', 'APPROVED', :u, now(), :u)", p=world.product, u=world.admin)


def test_only_administrators_approve_products(world):
    pending = world.new_product(approved=False)
    with app_conn(**office(world)) as c:
        with pytest.raises(E, match="administrator approval required"):
            run(c, "select approve_product(:p, :u, true)", p=pending, u=world.office)
    with app_conn(**office(world)) as c:
        with pytest.raises(E, match="only an administrator"):
            run(c, "update products set status = 'APPROVED' where id = :p", p=pending)
    with app_conn(**admin(world), commit=True) as c:
        run(c, "select approve_product(:p, :u, true)", p=pending, u=world.admin)
    assert osql("select status::text from products where id = :p", p=pending)[0][0] == "APPROVED"


# ---- stock ----------------------------------------------------------------------------------------------------------------------------
def balance(world, product, loc=None):
    r = osql("select quantity_pieces from stock_balances where product_id = :p and stock_location_id = :l", p=product, l=loc or world.godown)
    return r[0][0] if r else 0


def test_pending_stock_inward_does_not_increase_stock_and_approval_posts_exactly_once(world):
    with app_conn(**office(world), commit=True) as c:
        inward = run(c, "insert into stock_inwards (inward_number, destination_location_id, submitted_by) values (:n, :l, :u) returning id",
                     n="GRN-" + uuid.uuid4().hex[:8], l=world.godown, u=world.office)[0][0]
        run(c, "insert into stock_inward_items (stock_inward_id, product_id, quantity_pieces) values (:i, :p, 162)", i=inward, p=world.product)
    assert balance(world, world.product) == 0
    with app_conn(**admin(world), commit=True) as c:
        run(c, "select approve_stock_inward(:i, :u, true)", i=inward, u=world.admin)
    assert balance(world, world.product) == 162
    with app_conn(**admin(world)) as c:
        with pytest.raises(E, match="already decided"):
            run(c, "select approve_stock_inward(:i, :u, true)", i=inward, u=world.admin)
    assert balance(world, world.product) == 162
    assert osql("select count(*) from stock_movements where reference_id = :i", i=inward)[0][0] == 1


def test_rejected_inward_posts_nothing_and_decisions_are_final(world):
    inward = osql("insert into stock_inwards (inward_number, destination_location_id, submitted_by) values (:n, :l, :u) returning id",
                  n="GRN-" + uuid.uuid4().hex[:8], l=world.godown, u=world.office)[0][0]
    osql("insert into stock_inward_items (stock_inward_id, product_id, quantity_pieces) values (:i, :p, 50)", i=inward, p=world.product)
    with app_conn(**admin(world), commit=True) as c:
        run(c, "select approve_stock_inward(:i, :u, false, 'damaged')", i=inward, u=world.admin)
    assert balance(world, world.product) == 0
    with pytest.raises(E, match="illegal stock_inward status"):
        osql("update stock_inwards set status = 'PENDING' where id = :i", i=inward)


def test_office_cannot_approve_or_forge_approved_stock(world):
    inward = osql("insert into stock_inwards (inward_number, destination_location_id, submitted_by) values (:n, :l, :u) returning id",
                  n="GRN-" + uuid.uuid4().hex[:8], l=world.godown, u=world.office)[0][0]
    with app_conn(**office(world)) as c:
        with pytest.raises(E, match="administrator approval required"):
            run(c, "select approve_stock_inward(:i, :u, true)", i=inward, u=world.office)
    with app_conn(**office(world)) as c:
        with pytest.raises(E, match="only an administrator"):
            run(c, "update stock_inwards set status = 'APPROVED', approved_by = :u, approved_at = now() where id = :i", i=inward, u=world.office)
    with app_conn(**office(world)) as c:
        with pytest.raises(E, match="row-level security"):
            run(c, "insert into stock_movements (product_id, stock_location_id, movement_type, quantity_delta_pieces, reference_type, created_by) "
                   "values (:p, :l, 'INWARD_APPROVED', 100, 'STOCK_INWARD', :u)", p=world.product, l=world.godown, u=world.office)
    assert balance(world, world.product) == 0


def test_negative_stock_and_unapproved_products_are_refused(world):
    world.stock(world.product, 10)
    with app_conn(**admin(world)) as c:
        with pytest.raises(E, match="insufficient_stock"):
            run(c, "insert into stock_movements (product_id, stock_location_id, movement_type, quantity_delta_pieces, reference_type, created_by) "
                   "values (:p, :l, 'ADJUSTMENT_OUT', -11, 'ADJUSTMENT', :u)", p=world.product, l=world.godown, u=world.admin)
    pending = world.new_product(approved=False)
    with app_conn(**admin(world)) as c:
        with pytest.raises(E, match="not approved"):
            run(c, "insert into stock_movements (product_id, stock_location_id, movement_type, quantity_delta_pieces, reference_type, created_by) "
                   "values (:p, :l, 'ADJUSTMENT_IN', 5, 'ADJUSTMENT', :u)", p=pending, l=world.godown, u=world.admin)
    assert balance(world, world.product) == 10


def test_concurrent_stock_withdrawals_never_oversell(world):
    world.stock(world.product, 10)
    results, barrier = [], threading.Barrier(6)

    def take():
        barrier.wait()
        try:
            with app_conn(**admin(world), commit=True) as c:
                run(c, "insert into stock_movements (product_id, stock_location_id, movement_type, quantity_delta_pieces, reference_type, created_by) "
                       "values (:p, :l, 'SALE_DISPATCH', -5, 'ORDER', :u)", p=world.product, l=world.godown, u=world.admin)
            results.append("ok")
        except E as e:
            results.append("refused" if "insufficient_stock" in str(e) else repr(e))

    threads = [threading.Thread(target=take) for _ in range(6)]
    [t.start() for t in threads]
    [t.join() for t in threads]
    assert sorted(results) == ["ok", "ok"] + ["refused"] * 4
    assert balance(world, world.product) == 0


def test_stock_ledger_is_append_only_and_reconciles(world):
    world.stock(world.product, 40)
    with app_conn(**admin(world)) as c:
        for sql in ("update stock_movements set quantity_delta_pieces = 999", "delete from stock_movements", "truncate stock_movements",
                    "update stock_balances set quantity_pieces = 999", "insert into stock_balances (product_id, stock_location_id, quantity_pieces) values (gen_random_uuid(), gen_random_uuid(), 1)"):
            with pytest.raises(E):
                run(c, sql)
                c.rollback()
    with pytest.raises(E, match="append-only"):  # even the table owner is stopped by a trigger
        osql("update stock_movements set notes = 'x' where product_id = :p", p=world.product)
    assert osql("select count(*) from v_reconciliation_discrepancies")[0][0] == 0


def test_vehicle_loading_moves_stock_between_locations_once(world):
    world.stock(world.product, 100)
    with app_conn(user_id=world.salesman, role="SALESMAN", commit=True) as c:
        load = run(c, "insert into vehicle_loads (vehicle_id, salesman_id, created_by) values (:v, :s, :s) returning id", v=world.vehicle, s=world.salesman)[0][0]
        run(c, "insert into vehicle_load_items (vehicle_load_id, product_id, quantity_pieces) values (:l, :p, 60)", l=load, p=world.product)
    with app_conn(user_id=world.salesman, role="SALESMAN") as c:
        with pytest.raises(E, match="staff approval required"):
            run(c, "select approve_vehicle_load(:l, :u, true)", l=load, u=world.salesman)
    with app_conn(**admin(world), commit=True) as c:
        run(c, "select approve_vehicle_load(:l, :u, true)", l=load, u=world.admin)
    assert (balance(world, world.product), balance(world, world.product, world.vloc)) == (40, 60)
    with app_conn(**admin(world)) as c:
        with pytest.raises(E, match="already decided"):
            run(c, "select approve_vehicle_load(:l, :u, true)", l=load, u=world.admin)
    assert osql("select count(*) from v_reconciliation_discrepancies")[0][0] == 0


def test_vehicle_load_larger_than_godown_stock_fails_as_a_whole(world):
    world.stock(world.product, 20)
    load = osql("insert into vehicle_loads (vehicle_id, salesman_id, created_by) values (:v, :s, :o) returning id", v=world.vehicle, s=world.salesman, o=world.office)[0][0]
    osql("insert into vehicle_load_items (vehicle_load_id, product_id, quantity_pieces) values (:l, :p, 21)", l=load, p=world.product)
    with app_conn(**admin(world)) as c:
        with pytest.raises(E, match="insufficient_stock"):
            run(c, "select approve_vehicle_load(:l, :u, true)", l=load, u=world.admin)
    assert osql("select status from vehicle_loads where id = :l", l=load)[0][0] == "PENDING"
    assert balance(world, world.product) == 20
    with app_conn(**office(world)) as c:  # staff cannot approve a load they created (administrators can)
        with pytest.raises(E, match="you cannot approve"):
            run(c, "select approve_vehicle_load(:l, :u, true)", l=load, u=world.office)


def test_prebooking_never_reserves_stock(world):
    world.stock(world.product, 30)
    with app_conn(**customer(world), commit=True) as c:
        run(c, "insert into prebookings (customer_id, product_id, requested_quantity_pieces) values (:c, :p, 25)", c=world.cust1, p=world.product)
    assert balance(world, world.product) == 30
    assert osql("select count(*) from stock_movements where reference_type = 'PREBOOKING'")[0][0] == 0


# ---- orders and quantities ------------------------------------------------------------------------------------------------------------
def option(world, unit="CASE", product=None):
    return osql("select id, piece_quantity from product_packaging_options where product_id = :p and unit_code = :u", p=product or world.product, u=unit)[0]


def test_order_items_must_match_the_products_packaging(world):
    case_id, case_qty = option(world)
    half_id, half_qty = option(world, "HALF_CASE")
    with app_conn(**admin(world)) as c:
        order = new_order(c, world)
        ins = ("insert into order_items (order_id, product_id, packaging_option_id, ordered_quantity, quantity_pieces, unit_price, line_total, product_name_snapshot, product_code_snapshot) "
               "values (:o, :p, :k, :q, :pc, 33.3333, 100, 'Sample product', 'P1')")
        run(c, ins, o=order, p=world.product, k=case_id, q=18, pc=18 * case_qty)   # 18 cases = 162 pieces
        run(c, ins, o=order, p=world.product, k=half_id, q=2, pc=2 * half_qty)     # two half cases of 5 = 10 pieces, not 9
        with pytest.raises(E, match="must equal ordered quantity"):
            run(c, ins, o=order, p=world.product, k=case_id, q=2, pc=19)


def test_customers_cannot_order_units_the_agency_withheld_or_unapproved_products(world):
    half_id, half_qty = option(world, "HALF_CASE")
    osql("update product_packaging_options set customer_order_allowed = false where id = :i", i=half_id)
    ins = ("insert into order_items (order_id, product_id, packaging_option_id, ordered_quantity, quantity_pieces, unit_price, line_total, product_name_snapshot, product_code_snapshot) "
           "values (:o, :p, :k, 1, :pc, 1, 1, 'x', 'x')")
    with app_conn(**customer(world)) as c:
        order = run(c, "insert into orders (order_number, customer_id, created_by, subtotal, grand_total) values (:n, :c, :u, 1, 1) returning id",
                    n="ORD-" + uuid.uuid4().hex[:10], c=world.cust1, u=world.cust_user1)[0][0]
        with pytest.raises(E, match="cannot be ordered by customers"):
            run(c, ins, o=order, p=world.product, k=half_id, pc=half_qty)
    pending = world.new_product(approved=False)
    pk, pq = option(world, "CASE", pending)
    with app_conn(**admin(world)) as c:
        order = new_order(c, world)
        with pytest.raises(E, match="not in the active catalogue"):
            run(c, ins, o=order, p=pending, k=pk, pc=pq)


def test_order_status_transitions_are_validated_and_customers_may_only_cancel(world):
    with app_conn(**admin(world)) as c:
        o = new_order(c, world)
        with pytest.raises(E, match="illegal order status"):
            run(c, "update orders set status = 'DELIVERED' where id = :o", o=o)
    with app_conn(**admin(world)) as c:
        o = new_order(c, world)
        run(c, "update orders set status = 'CONFIRMED' where id = :o", o=o)
        run(c, "update orders set status = 'INVOICED' where id = :o", o=o)
    with app_conn(**customer(world), commit=True) as c:
        mine = run(c, "insert into orders (order_number, customer_id, created_by, subtotal, grand_total) values (:n, :c, :u, 1, 1) returning id",
                   n="ORD-" + uuid.uuid4().hex[:10], c=world.cust1, u=world.cust_user1)[0][0]
    with app_conn(**customer(world)) as c:
        with pytest.raises(E, match="customers may only set status"):
            run(c, "update orders set status = 'CONFIRMED' where id = :o", o=mine)
    with app_conn(**customer(world)) as c:
        assert run(c, "update orders set status = 'CANCELLED' where id = :o returning status", o=mine)[0][0] == "CANCELLED"


# ---- wallet and returns ---------------------------------------------------------------------------------------------------------------------------
def wallet(world, cust=None):
    return float(osql("select balance from wallet_accounts where customer_id = :c", c=cust or world.cust1)[0][0])


def return_with_value(world, value="500.00"):
    with app_conn(**customer(world), commit=True) as c:
        r = run(c, "insert into returns (return_number, customer_id) values (:n, :c) returning id", n="RET-" + uuid.uuid4().hex[:8], c=world.cust1)[0][0]
        run(c, "insert into return_items (return_id, product_id, quantity_pieces, unit_value) values (:r, :p, 5, 100)", r=r, p=world.product)
    with app_conn(**office(world), commit=True) as c:  # staff reviews and values the line; only an administrator can approve
        run(c, "update return_items set approved_quantity_pieces = 5, approved_value = :v where return_id = :r", r=r, v=value)
    return r


def test_return_approval_credits_the_wallet_exactly_once(world):
    r = return_with_value(world)
    with app_conn(**office(world)) as c:
        with pytest.raises(E, match="administrator approval required"):
            run(c, "select approve_return(:r, :u, true)", r=r, u=world.office)
    with app_conn(**admin(world), commit=True) as c:
        assert float(run(c, "select approve_return(:r, :u, true)", r=r, u=world.admin)[0][0]) == 500.0
    with app_conn(**admin(world)) as c:
        with pytest.raises(E, match="already decided"):
            run(c, "select approve_return(:r, :u, true)", r=r, u=world.admin)
    assert wallet(world) == 500.0
    assert osql("select count(*) from wallet_transactions where reference_id = :r", r=r)[0][0] == 1
    assert osql("select count(*) from v_reconciliation_discrepancies")[0][0] == 0


def test_database_blocks_duplicate_credits_negative_wallets_and_forged_entries(world):
    r = return_with_value(world, "200.00")
    with app_conn(**admin(world), commit=True) as c:
        run(c, "select approve_return(:r, :u, true)", r=r, u=world.admin)
    acct = osql("select id from wallet_accounts where customer_id = :c", c=world.cust1)[0][0]
    ins = "insert into wallet_transactions (wallet_account_id, transaction_type, amount, reference_type, idempotency_key) values (:a, :t, :m, 'TEST', :k)"
    with app_conn(**admin(world)) as c:
        with pytest.raises(E, match="duplicate key"):
            run(c, ins, a=acct, t="MANUAL_CREDIT", m=200, k=f"return:{r}")
    with app_conn(**admin(world)) as c:
        with pytest.raises(E, match="insufficient_wallet"):
            run(c, ins, a=acct, t="MANUAL_DEBIT", m=-200.01, k="k-" + uuid.uuid4().hex)
    with app_conn(**office(world)) as c:
        with pytest.raises(E, match="row-level security"):
            run(c, ins, a=acct, t="RETURN_CREDIT", m=999, k="k-" + uuid.uuid4().hex)
    with app_conn(**customer(world)) as c:
        with pytest.raises(E, match="row-level security"):
            run(c, ins, a=acct, t="MANUAL_CREDIT", m=999, k="k-" + uuid.uuid4().hex)
    with app_conn(**customer(world)) as c:
        with pytest.raises(E, match="exceeds wallet balance"):
            run(c, "insert into wallet_payout_requests (wallet_account_id, amount, payout_method) values (:a, 200.01, 'UPI')", a=acct)
    with pytest.raises(E, match="append-only"):
        osql("update wallet_transactions set notes = 'x' where wallet_account_id = :a", a=acct)
    assert wallet(world) == 200.0


def test_customers_cannot_value_their_own_returns(world):
    with app_conn(**customer(world)) as c:
        r = run(c, "insert into returns (return_number, customer_id) values (:n, :c) returning id", n="RET-" + uuid.uuid4().hex[:8], c=world.cust1)[0][0]
        with pytest.raises(E, match="set by agency staff"):
            run(c, "insert into return_items (return_id, product_id, quantity_pieces, approved_quantity_pieces, unit_value, approved_value) values (:r, :p, 5, 5, 100, 500)", r=r, p=world.product)


# ---- invoices, payments, delivery ----------------------------------------------------------------------------------------------------------------
def make_invoice(c, w):
    inv = run(c, "insert into invoices (invoice_number, customer_id, created_by) values (:n, :c, :u) returning id", n="INV-" + uuid.uuid4().hex[:8], c=w.cust1, u=w.admin)[0][0]
    ver = run(c, "insert into invoice_versions (invoice_id, version_number, subtotal, grand_total, created_by) values (:i, 1, 100, 100, :u) returning id", i=inv, u=w.admin)[0][0]
    run(c, "insert into invoice_items (invoice_version_id, product_id, product_name_snapshot, quantity_pieces, unit_price, line_total) values (:v, :p, 'Sample product', 9, 11.1111, 100)", v=ver, p=w.product)
    run(c, "update invoices set current_version_id = :v where id = :i", v=ver, i=inv)
    return inv, ver


def test_acknowledged_invoice_versions_are_immutable_and_revisions_create_new_versions(world):
    with app_conn(**admin(world)) as c:
        inv, ver = make_invoice(c, world)
        run(c, "update invoice_versions set revision_reason = 'typo fix before acknowledgement' where id = :v", v=ver)  # still editable
        run(c, "insert into invoice_acknowledgements (invoice_version_id, customer_id, action) values (:v, :c, 'ACCEPTED')", v=ver, c=world.cust1)
        with pytest.raises(E, match="immutable"):
            run(c, "update invoice_versions set subtotal = 1, grand_total = 1 where id = :v", v=ver)
        c.rollback()
    with app_conn(**admin(world)) as c:
        inv, ver = make_invoice(c, world)
        run(c, "insert into invoice_acknowledgements (invoice_version_id, customer_id, action) values (:v, :c, 'ACCEPTED')", v=ver, c=world.cust1)
        run(c, "update invoice_versions set payment_status = 'PAID' where id = :v", v=ver)  # payment progress is not a rewrite
        with pytest.raises(E, match="immutable"):
            run(c, "insert into invoice_items (invoice_version_id, product_id, product_name_snapshot, quantity_pieces, unit_price, line_total) values (:v, :p, 'x', 1, 1, 1)", v=ver, p=world.product)
    for sql, match in (("update invoice_items set unit_price = 1", "permission denied|never edited"), ("delete from invoice_versions", "permission denied|never deleted"),
                       ("delete from invoice_items", "permission denied|never deleted")):
        with app_conn(**admin(world)) as c:
            inv, ver = make_invoice(c, world)
            run(c, "insert into invoice_acknowledgements (invoice_version_id, customer_id, action) values (:v, :c, 'ACCEPTED')", v=ver, c=world.cust1)
            with pytest.raises(E, match=match):
                run(c, sql)
    with app_conn(**admin(world)) as c:
        inv, ver = make_invoice(c, world)
        run(c, "insert into invoice_acknowledgements (invoice_version_id, customer_id, action) values (:v, :c, 'ACCEPTED')", v=ver, c=world.cust1)
        v2 = run(c, "insert into invoice_versions (invoice_id, version_number, subtotal, grand_total, revision_reason, created_by) values (:i, 2, 90, 90, 'corrected quantity', :u) returning id",
                 i=inv, u=world.admin)[0][0]
        run(c, "update invoices set current_version_id = :v where id = :i", v=v2, i=inv)  # history untouched; a new version became current
        with pytest.raises(E):
            run(c, "insert into invoice_versions (invoice_id, version_number, subtotal, grand_total, created_by) values (:i, 2, 1, 1, :u)", i=inv, u=world.admin)


def test_only_the_invoice_customer_can_acknowledge_and_only_once(world):
    with app_conn(**admin(world)) as c:
        inv, ver = make_invoice(c, world)
        with pytest.raises(E, match="does not own"):
            run(c, "insert into invoice_acknowledgements (invoice_version_id, customer_id, action) values (:v, :c, 'ACCEPTED')", v=ver, c=world.cust2)
    with app_conn(**admin(world)) as c:
        inv, ver = make_invoice(c, world)
        run(c, "insert into invoice_acknowledgements (invoice_version_id, customer_id, action) values (:v, :c, 'ACCEPTED')", v=ver, c=world.cust1)
        with pytest.raises(E, match="duplicate key"):
            run(c, "insert into invoice_acknowledgements (invoice_version_id, customer_id, action) values (:v, :c, 'ACCEPTED')", v=ver, c=world.cust1)


def test_payment_allocations_cannot_exceed_the_payment(world):
    with app_conn(**admin(world)) as c:
        inv, _ = make_invoice(c, world)
        pay = run(c, "insert into payments (customer_id, payment_reference, payment_method, amount, received_by) values (:c, :r, 'CASH', 100, :u) returning id",
                  c=world.cust1, r="PAY-" + uuid.uuid4().hex[:8], u=world.admin)[0][0]
        run(c, "insert into payment_allocations (payment_id, invoice_id, allocated_amount) values (:p, :i, 100.01)", p=pay, i=inv)
        with pytest.raises(E, match="exceed payment amount"):
            c.exec_driver_sql("set constraints all immediate")


def test_delivery_reminders_stop_only_when_the_delivery_ends(world):
    # deliveries are written only by the SECURITY DEFINER workflow functions since 0044, so the invariant is exercised as the table owner
    with app_conn(**admin(world), commit=True) as c:
        o = new_order(c, world)
    d = osql("insert into deliveries (order_id, delivery_number, assigned_salesman_id) values (:o, :n, :s) returning id", o=o, n="DLV-" + uuid.uuid4().hex[:8], s=world.salesman)[0][0]
    osql("insert into delivery_reminders (delivery_id, reminder_type, scheduled_at) values (:d, 'FIRST_DAY', now())", d=d)
    osql("update delivery_reminders set status = 'ACKNOWLEDGED', acknowledged_by = :u, acknowledged_at = now() where delivery_id = :d", d=d, u=world.admin)
    assert osql("select status from deliveries where id = :d", d=d)[0][0] == "PENDING"  # acknowledging is not delivering
    osql("update deliveries set status = 'OUT_FOR_DELIVERY' where id = :d", d=d)
    assert osql("select status from delivery_reminders where delivery_id = :d", d=d)[0][0] == "ACKNOWLEDGED"
    osql("update deliveries set status = 'DELIVERED', delivered_at = now() where id = :d", d=d)
    assert osql("select status from delivery_reminders where delivery_id = :d", d=d)[0][0] == "STOPPED"


# ---- shop stock, users, numbering, audit ---------------------------------------------------------------------------------------------------------
def test_customer_reported_stock_is_distinguished_from_agency_supply(world):
    ins = "insert into shop_stock_movements (customer_id, product_id, quantity_delta_pieces, movement_type, source, recorded_by) values (:c, :p, 12, 'REPORT', :s, :u)"
    with app_conn(**customer(world), commit=True) as c:
        run(c, ins, c=world.cust1, p=world.product, s="CUSTOMER_REPORTED", u=world.cust_user1)
    with app_conn(**customer(world)) as c:
        with pytest.raises(E, match="row-level security"):
            run(c, ins, c=world.cust1, p=world.product, s="AGENCY_DELIVERY", u=world.cust_user1)
    with app_conn(user_id=world.salesman, role="SALESMAN", commit=True) as c:
        run(c, ins, c=world.cust1, p=world.product, s="AGENCY_DELIVERY", u=world.salesman)
    with app_conn(**customer(world)) as c:
        with pytest.raises(E, match="permission denied|append-only"):
            run(c, "update shop_stock_movements set quantity_delta_pieces = 1", )


def test_account_creation_and_privilege_rules(world):
    ins = "insert into users (full_name, phone, password_hash, role) values ('New User', :p, 'x', :r)"
    with app_conn(**office(world)) as c:
        with pytest.raises(E):
            run(c, ins, p="9" + uuid.uuid4().hex[:9].translate(str.maketrans("abcdef", "123456")), r="SALESMAN")
    with app_conn(**office(world)) as c:
        run(c, ins, p="8" + str(uuid.uuid4().int)[:9], r="CUSTOMER")
    with app_conn(**customer(world)) as c:
        with pytest.raises(E):
            run(c, "update users set role = 'ADMIN' where id = :u", u=world.cust_user1)
    with app_conn(**admin(world)) as c:
        run(c, ins, p="7" + str(uuid.uuid4().int)[:9], r="SALESMAN")


def test_salesman_must_hold_the_salesman_role(world):
    with pytest.raises(E, match="must be a SALESMAN"):
        osql("insert into vehicle_assignments (vehicle_id, salesman_id, assigned_from) values (:v, :u, now() + interval '5 days')", v=world.vehicle, u=world.office)
    with pytest.raises(E, match="must be a CUSTOMER"):
        osql("insert into customers (user_id, shop_name, owner_name, address, city, postal_code, phone) values (:u, 's', 'o', 'a', 'c', '1', '9')", u=world.salesman)


def test_document_numbers_are_unique_and_the_invoice_prefix_comes_from_the_agency(world):
    with app_conn(**admin(world)) as c:
        run(c, "insert into agency_profile (id, legal_name, display_name, address_line1, city, state, postal_code, phone, email, invoice_prefix) "
               "values (1, 'L', 'D', 'a', 'c', 's', '1', '9000000000', 'a@example.com', 'SRS') on conflict (id) do update set invoice_prefix = 'SRS'")
        a, b = run(c, "select next_doc_number('INVOICE'), next_doc_number('INVOICE')")[0]
        assert a.startswith("SRS-") and b.startswith("SRS-") and a < b
        assert run(c, "select next_doc_number('ORDER')")[0][0].startswith("ORD-")
        with pytest.raises(E, match="unknown document kind"):
            run(c, "select next_doc_number('NOPE')")


def test_sensitive_changes_are_audited_without_secrets(world):
    with app_conn(**admin(world), commit=True) as c:
        uid = run(c, "insert into users (full_name, phone, password_hash, role) values ('Audit User', :p, 'argon2-hash-value', 'OFFICE_STAFF') returning id", p="6" + str(uuid.uuid4().int)[:9])[0][0]
        pid = run(c, "insert into product_prices (product_id, full_case_price, piece_price, effective_from, created_by) values (:p, 10, 1, now() + interval '30 days', :u) returning id",
                  p=world.product, u=world.admin)[0][0]
    rows = osql("select actor_user_id, after_data::text from audit_logs where entity_id in (:u, :p)", u=uid, p=pid)
    assert len(rows) == 2 and all(str(r[0]) == str(world.admin) for r in rows)
    assert all("argon2-hash-value" not in r[1] and "password_hash" not in r[1] for r in rows)
    with app_conn(**admin(world)) as c:
        for sql in ("update audit_logs set action = 'x'", "delete from audit_logs"):
            with pytest.raises(E):
                run(c, sql)
                c.rollback()
