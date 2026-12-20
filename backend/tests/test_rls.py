"""Row-level security as the restricted runtime role: what each of the four roles can and cannot see or write."""
import uuid

import pytest
from sqlalchemy.exc import DBAPIError

from tests.conftest import app_conn, osql, run

E = DBAPIError
BUSINESS = ["customers", "orders", "invoices", "payments", "wallet_accounts", "wallet_transactions", "stock_movements", "stock_balances", "products",
            "product_prices", "audit_logs", "notifications", "returns", "suppliers", "purchase_orders", "shop_stock_movements", "agency_profile", "users"]


def count(c, table, where="true", **p):
    return run(c, f"select count(*) from {table} where {where}", **p)[0][0]


def seed(world):
    """Orders, an invoice and a payment for both customers, written by an administrator."""
    out = {}
    with app_conn(user_id=world.admin, role="ADMIN", commit=True) as c:
        for n, cust in ((1, world.cust1), (2, world.cust2)):
            out[f"order{n}"] = run(c, "insert into orders (order_number, customer_id, created_by, subtotal, grand_total, salesman_id) values (:n, :c, :u, 10, 10, :s) returning id",
                                   n="ORD-" + uuid.uuid4().hex[:10], c=cust, u=world.admin, s=world.salesman if n == 1 else None)[0][0]
            out[f"inv{n}"] = run(c, "insert into invoices (invoice_number, customer_id, created_by) values (:n, :c, :u) returning id", n="INV-" + uuid.uuid4().hex[:8], c=cust, u=world.admin)[0][0]
            run(c, "insert into payments (customer_id, payment_reference, payment_method, amount, received_by) values (:c, :r, 'CASH', 5, :u)", c=cust, r="PAY-" + uuid.uuid4().hex[:8], u=world.admin)
    return out


def test_no_context_means_no_rows_anywhere(world):
    seed(world)
    with app_conn() as c:
        assert {t: count(c, t) for t in BUSINESS} == {t: 0 for t in BUSINESS}


def test_a_customer_sees_only_their_own_records(world):
    ids = seed(world)
    with app_conn(user_id=world.cust_user1, role="CUSTOMER") as c:
        assert count(c, "customers") == 1 and count(c, "users") == 1 and count(c, "wallet_accounts") == 1
        assert [r[0] for r in run(c, "select id from orders")] == [ids["order1"]]
        assert count(c, "invoices") == 1 and count(c, "payments") == 1
        assert count(c, "orders", "id = :o", o=ids["order2"]) == 0
        for hidden in ("audit_logs", "stock_movements", "stock_balances", "suppliers", "purchase_orders", "idempotency_keys", "outbox_events", "refresh_tokens", "app_settings"):
            assert count(c, hidden) == 0, hidden
    with app_conn(user_id=world.cust_user2, role="CUSTOMER") as c:
        assert [r[0] for r in run(c, "select id from orders")] == [ids["order2"]]


def test_a_customer_sees_only_the_approved_current_catalogue(world):
    pending = world.new_product(approved=False)
    with app_conn(user_id=world.cust_user1, role="CUSTOMER") as c:
        assert count(c, "products", "id = :p", p=pending) == 0 and count(c, "product_prices", "product_id = :p", p=pending) == 0
        assert count(c, "products", "id = :p", p=world.product) == 1 and count(c, "product_packaging_options", "product_id = :p", p=world.product) == 4
    with app_conn(user_id=world.office, role="OFFICE_STAFF") as c:
        assert count(c, "products", "id = :p", p=pending) == 1  # staff see proposals


def test_customers_cannot_write_outside_their_own_records(world):
    ids = seed(world)
    with app_conn(user_id=world.cust_user1, role="CUSTOMER") as c:
        for sql in ("insert into products (product_code, name, category_id, created_by) select 'X', 'x', id, :u from categories limit 1",
                    "insert into suppliers (name) values ('x')", "update agency_profile set display_name = 'x'",
                    "insert into stock_movements (product_id, stock_location_id, movement_type, quantity_delta_pieces, reference_type, created_by) values (gen_random_uuid(), gen_random_uuid(), 'X', 1, 'X', :u)"):
            with pytest.raises(E):
                run(c, sql, u=world.cust_user1)
                c.rollback()
    with app_conn(user_id=world.cust_user1, role="CUSTOMER") as c:
        assert run(c, "update orders set notes = 'hacked' where id = :o returning id", o=ids["order2"]) == []  # another customer's order: nothing matches
    with app_conn(user_id=world.cust_user1, role="CUSTOMER") as c:
        with pytest.raises(E, match="row-level security"):  # cannot create an order for someone else
            run(c, "insert into orders (order_number, customer_id, created_by, subtotal, grand_total) values (:n, :c, :u, 1, 1)", n="ORD-" + uuid.uuid4().hex[:10], c=world.cust2, u=world.cust_user1)


def test_a_salesman_sees_every_customer_but_only_their_own_vehicle_and_stock(world):
    ids = seed(world)
    world.stock(world.product, 50)
    with app_conn(user_id=world.salesman, role="SALESMAN") as c:
        seen = {r[0] for r in run(c, "select id from customers")}
        assert {world.cust1, world.cust2} <= seen  # 0061: every customer, whatever the route
        assert ids["order1"] in {r[0] for r in run(c, "select id from orders")}
        assert count(c, "stock_locations") == 1 and run(c, "select id from stock_locations")[0][0] == world.vloc  # the godown is not theirs
        assert count(c, "stock_balances", "stock_location_id = :g", g=world.godown) == 0
        assert count(c, "invoices") >= 1 and count(c, "audit_logs") == 0 and count(c, "suppliers") == 0


def test_staff_visibility_and_the_audit_log(world):
    seed(world)
    with app_conn(user_id=world.office, role="OFFICE_STAFF") as c:
        assert count(c, "customers") >= 2 and count(c, "audit_logs") == 0
        with pytest.raises(E, match="row-level security"):
            run(c, "insert into app_settings (setting_key, setting_value) values ('k', '{}')")
    with app_conn(user_id=world.admin, role="ADMIN") as c:
        assert count(c, "audit_logs") > 0
        run(c, "insert into app_settings (setting_key, setting_value) values (:k, '{}')", k="k" + uuid.uuid4().hex[:6])


def test_file_metadata_visibility(world):
    ids = seed(world)
    with app_conn(user_id=world.admin, role="ADMIN", commit=True) as c:
        for bucket, etype, eid in (("invoice-pdfs", "invoice", ids["inv1"]), ("agency-assets", None, None)):
            run(c, "insert into file_assets (bucket_name, object_path, original_filename, mime_type, file_size_bytes, owner_user_id, entity_type, entity_id, upload_status) "
                   "values (:b, :p, 'f', 'application/pdf', 10, :u, :t, :e, 'UPLOADED')", b=bucket, p=bucket + "/" + uuid.uuid4().hex, u=world.admin, t=etype, e=eid)
    with app_conn(user_id=world.cust_user1, role="CUSTOMER") as c:
        buckets = {r[0] for r in run(c, "select bucket_name from file_assets")}
        assert {"invoice-pdfs", "agency-assets"} <= buckets
    with app_conn(user_id=world.cust_user2, role="CUSTOMER") as c:
        buckets = {r[0] for r in run(c, "select bucket_name from file_assets")}
        assert "invoice-pdfs" not in buckets and "agency-assets" in buckets  # branding is shared, someone else's invoice is not


def test_request_context_cannot_be_used_to_borrow_internal_privileges(world):
    seed(world)
    with app_conn(user_id=world.cust_user1, role="CUSTOMER") as c:
        assert count(c, "users") == 1 and count(c, "refresh_tokens") == 0 and count(c, "outbox_events") == 0
    with app_conn(auth=True) as c:  # only server code sets this; with it, sign-in can look up an account
        assert count(c, "users") >= 5
        assert count(c, "orders") == 0 and count(c, "wallet_accounts") == 0
