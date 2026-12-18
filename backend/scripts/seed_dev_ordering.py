"""Give the LOCAL development database what Create Bill needs: a route, an approved product with a price, godown stock, and the order flow switched ON.

* Refuses to run unless the database is on localhost, is named inaivo_local_dev, and ENV is not production. It never reads backend/.env for credentials: MIGRATION_DATABASE_URL must be exported
  (scripts/dev_local.sh does this) and points at the local throw-away database.
* Run seed_dev_accounts.py first (it creates the four DEV sign-in accounts and the DEV customer shop). This script only adds catalogue, stock and the flag. Idempotent.
* The flag row is written to THIS local database only. The repository default and production stay OFF.

    cd backend && MIGRATION_DATABASE_URL=postgresql+psycopg://inaivo_owner:owner_pw@localhost:5432/inaivo_local_dev python3 scripts/seed_dev_ordering.py
"""
import os
import sys
import uuid
from pathlib import Path
from urllib.parse import urlparse

sys.path.insert(0, str(Path(__file__).resolve().parents[1]))

from sqlalchemy import create_engine, text

url = os.environ.get("MIGRATION_DATABASE_URL", "")
p = urlparse(url.replace("postgresql+psycopg://", "postgresql://"))
if (p.hostname or "").lower() not in ("localhost", "127.0.0.1", "::1") or p.path.strip("/") != "inaivo_local_dev" or os.environ.get("ENV", "development") == "production":
    sys.exit("refused: this script only runs against the local database inaivo_local_dev")

eng = create_engine(url)
with eng.begin() as c:
    q = lambda sql, **k: c.execute(text(sql), k).fetchall()   # noqa: E731
    users = {r[0]: r[1] for r in q("select role, id from users where phone in ('9000090001','9000090002','9000090003','9000090004')")}
    if len(users) < 4:
        sys.exit("run scripts/seed_dev_accounts.py first (the four DEV accounts are missing)")
    admin, office, sales = users["ADMIN"], users["OFFICE_STAFF"], users["SALESMAN"]
    cust = q("select c.id from customers c join users u on u.id = c.user_id where u.phone = '9000090004'")[0][0]

    if not q("select 1 from routes where route_code = 'DEVRT'"):
        rid = q("insert into routes (route_name, route_code) values ('DEV Route', 'DEVRT') returning id")[0][0]
        q("insert into salesman_route_assignments (salesman_id, route_id, effective_from) values (:s, :r, current_date - 30) returning 1", s=sales, r=rid)
        q("insert into customer_route_assignments (customer_id, route_id, effective_from) values (:c, :r, current_date - 30) returning 1", c=cust, r=rid)

    prod = q("select id from products where product_code = 'DEVCOLA'")
    if prod:
        pid = prod[0][0]
    else:
        cat = q("insert into categories (name) values ('DEV Category') returning id")[0][0]
        pid = q("insert into products (product_code, name, category_id, tax_rate, status, created_by, approved_by, approved_at) "
                "values ('DEVCOLA', 'DEV Cola 250 ml', :cat, 0, 'APPROVED', :a, :a, now()) returning id", cat=cat, a=admin)[0][0]
        for unit, name, qty in (("CASE", "Case", 12), ("PIECE", "Piece", 1)):
            q("insert into product_packaging_options (product_id, unit_code, display_name, piece_quantity) values (:p, :u, :n, :q) returning 1", p=pid, u=unit, n=name, q=qty)
        q("insert into product_prices (product_id, full_case_price, piece_price, effective_from, approval_status, approved_by, approved_at, created_by) "
          "values (:p, 240.00, 20.0000, now() - interval '1 day', 'APPROVED', :a, now(), :a) returning 1", p=pid, a=admin)

    god = q("select id from stock_locations where location_type = 'GODOWN' and active limit 1")
    gid = god[0][0] if god else q("insert into stock_locations (name, location_type) values ('DEV Godown', 'GODOWN') returning id")[0][0]
    if not q("select 1 from stock_inwards where inward_number = 'GRN-DEV-SEED'"):
        iid = q("insert into stock_inwards (inward_number, destination_location_id, submitted_by) values ('GRN-DEV-SEED', :l, :u) returning id", l=gid, u=office)[0][0]
        q("insert into stock_inward_items (stock_inward_id, product_id, quantity_pieces) values (:i, :p, 1200) returning 1", i=iid, p=pid)
        c.exec_driver_sql("select set_config('app.user_id', %s, true), set_config('app.role', 'ADMIN', true), set_config('app.auth', 'on', true), set_config('app.worker', '', true)", (str(admin),))
        q("select approve_stock_inward(:i, :u, true)", i=iid, u=admin)

    # A second approved product, so a multi-product order can be tried (24 per case, 480 per case, 1200 pieces in the godown).
    jp = q("select id from products where product_code = 'DEVJUICE'")
    if jp:
        jid = jp[0][0]
    else:
        cat2 = q("select id from categories where name = 'DEV Category'")[0][0]
        jid = q("insert into products (product_code, name, category_id, tax_rate, status, created_by, approved_by, approved_at) "
                "values ('DEVJUICE', 'DEV Mango Juice 200 ml', :cat, 0, 'APPROVED', :a, :a, now()) returning id", cat=cat2, a=admin)[0][0]
        for unit, name, qty in (("CASE", "Case", 24), ("PIECE", "Piece", 1)):
            q("insert into product_packaging_options (product_id, unit_code, display_name, piece_quantity) values (:p, :u, :n, :q) returning 1", p=jid, u=unit, n=name, q=qty)
        q("insert into product_prices (product_id, full_case_price, piece_price, effective_from, approval_status, approved_by, approved_at, created_by) "
          "values (:p, 480.00, 20.0000, now() - interval '1 day', 'APPROVED', :a, now(), :a) returning 1", p=jid, a=admin)
    if not q("select 1 from stock_inwards where inward_number = 'GRN-DEV-SEED2'"):
        iid = q("insert into stock_inwards (inward_number, destination_location_id, submitted_by) values ('GRN-DEV-SEED2', :l, :u) returning id", l=gid, u=office)[0][0]
        q("insert into stock_inward_items (stock_inward_id, product_id, quantity_pieces) values (:i, :p, 1200) returning 1", i=iid, p=jid)
        c.exec_driver_sql("select set_config('app.user_id', %s, true), set_config('app.role', 'ADMIN', true), set_config('app.auth', 'on', true), set_config('app.worker', '', true)", (str(admin),))
        q("select approve_stock_inward(:i, :u, true)", i=iid, u=admin)

    # A second customer who is on NO route, so the salesman's eligibility rule can be seen: staff can order for DEV Other Shop, the DEV salesman cannot. It has no usable sign-in (random hash, never shown).
    if not q("select 1 from customers where shop_name = 'DEV Other Shop'"):
        from app.security.passwords import hash_password
        import secrets
        uid = q("insert into users (full_name, phone, password_hash, role, must_change_password, status) values ('DEV Other Customer', '9000090005', :h, 'CUSTOMER', false, 'ACTIVE') returning id", h=hash_password(secrets.token_urlsafe(24)))[0][0]
        cid2 = q("insert into customers (user_id, shop_name, owner_name, address, city, postal_code, phone) values (:u, 'DEV Other Shop', 'DEV Other Customer', 'Development only', 'Local', '000000', '9000090005') returning id", u=uid)[0][0]
        q("insert into wallet_accounts (customer_id) values (:c) returning 1", c=cid2)

    if not q("select 1 from agency_profile"):   # the app reads the agency profile for its header; the local database starts without one
        q("insert into agency_profile (id, legal_name, display_name, address_line1, city, state, postal_code, phone, email) "
          "values (1, 'DEV Agency (local)', 'DEV Agency', 'Local test address', 'Local', 'Tamil Nadu', '600001', '9000000000', 'dev-agency@example.invalid') returning 1")
    q("insert into app_settings (setting_key, setting_value) values ('orders.preparation_flow', 'true'::jsonb) "
      "on conflict (setting_key) do update set setting_value = excluded.setting_value returning 1")
print("local dev database ready: product DEVCOLA (12 per case, 1200 pieces in stock), order flow ON in inaivo_local_dev only")
