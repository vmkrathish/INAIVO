"""Agency setup and demonstration data for a fresh INAIVO database.

Everything here runs as the signed-in ADMIN through the restricted runtime role, exactly like a real request: row-level security, workflow
triggers, ledgers and audit rules all apply, and the approval functions do the approving. Nothing writes a stock movement, a stock balance, a
wallet entry or an audit row directly, and no constraint or policy is bypassed.

Demonstration data is marked: names start with "[DEMO]", codes start with "DEMO-", and the app_settings row 'demo_data.v1' records the seed.
Every step looks for its natural key first, so running it again changes nothing.

Deliberately NOT created: HSN or tax rules (none are verified), GSTIN, addresses, e-mail, logo, product images, salesman or staff accounts,
orders, invoices, payments, collections, settlements, wallets, returns, complaints or purchase orders.
"""
import json
import secrets
from decimal import ROUND_HALF_UP, Decimal
from uuid import UUID

from sqlalchemy import text
from sqlalchemy.orm import Session

from app.security.passwords import hash_password

PENDING_HASH = "!pending-bootstrap"  # a value no password can match: the account cannot sign in until the one-time password step replaces it
DEMO_NOTE = "DEMO DATA: illustrative record, not a real item or transaction."

MANUFACTURERS = ["[DEMO] Northfield Foods (fictional)", "[DEMO] Riverbend Beverages (fictional)", "[DEMO] Greenleaf Home Care (fictional)"]
BRANDS = [("[DEMO] Sparkle", 1), ("[DEMO] Orchard Fresh", 1), ("[DEMO] Crispo", 0), ("[DEMO] Cocoa Crunch", 0), ("[DEMO] FreshMint", 2)]  # (name, manufacturer index)
CATEGORIES = ["[DEMO] Soft drinks", "[DEMO] Juices", "[DEMO] Snacks", "[DEMO] Biscuits", "[DEMO] Personal care"]
PRICE_CATEGORIES = ["[DEMO] Retail", "[DEMO] Wholesale", "[DEMO] Institutional"]
SUPPLIERS = ["[DEMO] Supplier A (fictional)", "[DEMO] Supplier B (fictional)"]
ROUTES = ["[DEMO] Route A", "[DEMO] Route B", "[DEMO] Route C"]
VEHICLES = [("DEMO-VEH-001", "[DEMO] Delivery van 1"), ("DEMO-VEH-002", "[DEMO] Delivery van 2")]
GODOWN = "Main Godown"                 # the name people see
LEGACY_GODOWN = "[DEMO] Main godown"   # the name older databases still hold until migration 0039 renames that row; the seed accepts either so it never adds a second godown
CUSTOMER_ROUTE = [0, 0, 1, 1, 2]  # route index for customers 1..5

# code, name, brand index, category index, pieces per case, half case, quarter case, illustrative retailer case price (INR), opening stock in pieces, illustrative piece MRP (INR)
PRODUCTS = [
    ("DEMO-001", "[DEMO] Sparkle Lemon Soda 250 ml", 0, 0, 9, 5, 3, "300.00", 162, "40.00"),      # 18 cases
    ("DEMO-002", "[DEMO] Orchard Mango Drink 200 ml", 1, 1, 12, 6, 3, "240.00", 240, "25.00"),    # 20 cases
    ("DEMO-003", "[DEMO] Crispo Salted Chips 50 g", 2, 2, 24, 12, 6, "410.00", 240, "20.00"),     # 10 cases; the piece rate does not divide evenly
    ("DEMO-004", "[DEMO] Cocoa Crunch Biscuits 100 g", 3, 3, 10, 5, None, "475.50", 300, "55.00"),  # 30 cases, no quarter case
    ("DEMO-005", "[DEMO] FreshMint Toothpaste 80 g", 4, 4, 8, 4, 2, "636.00", 120, "110.00"),      # 15 cases
]
UNITS = (("CASE", "Case"), ("HALF_CASE", "Half case"), ("QUARTER_CASE", "Quarter case"), ("PIECE", "Piece"))
GRN = "DEMO-GRN-0001"


def _one(db: Session, sql: str, **p):
    return db.execute(text(sql), p).scalar_one()


def _first(db: Session, sql: str, **p):
    row = db.execute(text(sql), p).first()
    return row[0] if row else None


def setup_agency(db: Session, admin_id: UUID, display_name: str, owner_name: str) -> bool:
    """Creates the single agency profile with only what the owner supplied. The database requires a value for address, city, state, postal
    code, phone and e-mail, so those are stored EMPTY (nothing is invented) and the owner fills them in the Agency profile screen. An existing
    profile is never overwritten (an owner name already recorded stays)."""
    created = db.execute(text(
        "insert into agency_profile (id, legal_name, display_name, owner_name, address_line1, city, state, postal_code, country_code, phone, email, currency_code, updated_by) "
        "values (1, '', :d, :o, '', '', '', '', 'IN', '', '', 'INR', :a) on conflict (id) do nothing returning id"), {"d": display_name, "o": owner_name, "a": admin_id}).first() is not None
    db.execute(text("update agency_profile set owner_name = :o where id = 1 and owner_name is null"), {"o": owner_name})
    return created


def seed_demo(db: Session, admin_id: UUID) -> dict[str, int]:
    a = {"a": admin_id}
    man = [_ensure(db, "insert into manufacturers (name) values (:n) on conflict (name) do nothing", "select id from manufacturers where name = :n", n=n) for n in MANUFACTURERS]
    brands = [_ensure(db, "insert into brands (name, manufacturer_id) values (:n, :m) on conflict (name, manufacturer_id) do nothing",
                      "select id from brands where name = :n and manufacturer_id = :m", n=n, m=man[m]) for n, m in BRANDS]
    cats = [_ensure(db, "insert into categories (name) select cast(:n as varchar) where not exists (select 1 from categories where name = :n and parent_id is null)",
                    "select id from categories where name = :n and parent_id is null", n=n) for n in CATEGORIES]
    for n in PRICE_CATEGORIES:
        db.execute(text("insert into price_categories (name, description) values (:n, :d) on conflict (name) do nothing"), {"n": n, "d": DEMO_NOTE})
    supplier = [_ensure(db, "insert into suppliers (name) select cast(:n as varchar) where not exists (select 1 from suppliers where name = :n)", "select id from suppliers where name = :n", n=n) for n in SUPPLIERS]
    routes = [_ensure(db, "insert into routes (route_name, description) values (:n, :d) on conflict (route_name) do nothing", "select id from routes where route_name = :n", n=n, d=DEMO_NOTE) for n in ROUTES]
    vehicles = [_ensure(db, "insert into vehicles (registration_number, vehicle_name) values (:r, :n) on conflict (registration_number) do nothing",
                        "select id from vehicles where registration_number = :r", r=r, n=n) for r, n in VEHICLES]
    godown = _first(db, "select id from stock_locations where location_type = 'GODOWN' and name in (:a, :b) order by (name = :a) desc limit 1", a=GODOWN, b=LEGACY_GODOWN)
    if godown is None:
        godown = _ensure(db, "insert into stock_locations (name, location_type) values (:n, 'GODOWN') on conflict (name) do nothing", "select id from stock_locations where name = :n", n=GODOWN)
    for i, v in enumerate(vehicles, 1):
        _ensure(db, "insert into stock_locations (name, location_type, vehicle_id) values (:n, 'VEHICLE', :v) on conflict (name) do nothing",
                "select id from stock_locations where name = :n", n=f"[DEMO] Van {i} stock", v=v)

    for i in range(1, 6):  # customers: a sign-in account that CANNOT be used (inactive, unguessable password nobody holds) plus the shop record
        phone = f"000000010{i}"
        uid = _first(db, "select id from users where phone = :p", p=phone)
        if uid is None:
            uid = _one(db, "insert into users (full_name, phone, password_hash, role, status, created_by) values (:n, :p, :h, 'CUSTOMER', 'INACTIVE', :a) returning id",
                       n=f"[DEMO] Customer {i}", p=phone, h=hash_password(secrets.token_urlsafe(32)), **a)
        cid = _ensure(db, "insert into customers (user_id, shop_name, owner_name, address, city, postal_code, phone, route_id, created_by) "
                          "values (:u, :s, :o, 'DEMO - not a real address', 'Demo City', '000000', :p, :r, :a) on conflict (user_id) do nothing",
                      "select id from customers where user_id = :u", u=uid, s=f"[DEMO] Customer Shop {i}", o=f"[DEMO] Owner {i}", p=phone, r=routes[CUSTOMER_ROUTE[i - 1]], **a)
        db.execute(text("insert into customer_route_assignments (customer_id, route_id, effective_from) select cast(:c as uuid), cast(:r as uuid), current_date "
                        "where not exists (select 1 from customer_route_assignments where customer_id = :c)"), {"c": cid, "r": routes[CUSTOMER_ROUTE[i - 1]]})

    product_ids = {}
    for item in PRODUCTS:
        code, name, b, c, per_case, half, quarter, price = item[:8]
        pid = _ensure(db, "insert into products (product_code, name, description, brand_id, category_id, manufacturer_id, created_by) "
                          "values (:c, :n, :d, :b, :cat, :m, :a) on conflict (product_code) do nothing",
                      "select id from products where product_code = :c", c=code, n=name, d=DEMO_NOTE, b=brands[b], cat=cats[c], m=man[BRANDS[b][1]], **a)
        product_ids[code] = pid
        if _one(db, "select status::text from products where id = :p", p=pid) == "PENDING":
            db.execute(text("select approve_product(:p, :a, true)"), {"p": pid, **a})  # the real approval workflow (administrator only)
        sizes = {"CASE": per_case, "HALF_CASE": half, "QUARTER_CASE": quarter, "PIECE": 1}
        for unit, label in UNITS:
            if sizes[unit] is not None:
                db.execute(text("insert into product_packaging_options (product_id, unit_code, display_name, piece_quantity) values (:p, :u, :n, :q) on conflict (product_id, unit_code) do nothing"),
                           {"p": pid, "u": unit, "n": label, "q": sizes[unit]})
        full, mrp = Decimal(price), Decimal(item[9])
        piece_price = (full / per_case).quantize(Decimal("0.0001"), rounding=ROUND_HALF_UP)  # a reference rate; every billed amount is computed once per line from the case price
        latest = db.execute(text("select id, approval_status::text, piece_mrp from product_prices where product_id = :p and approval_status in ('PENDING', 'APPROVED') order by created_at desc limit 1"), {"p": pid}).first()
        if latest is None or (latest[1] == "APPROVED" and latest[2] is None):  # no price yet, or an older price without an MRP: a NEW version (history is kept)
            price_id = _one(db, "insert into product_prices (product_id, full_case_price, piece_price, piece_mrp, pieces_per_case, effective_from, created_by) values (:p, :f, :pp, :m, :n, now(), :a) returning id",
                            p=pid, f=full, pp=piece_price, m=mrp, n=per_case, **a)
        else:
            price_id = latest[0]
        if _one(db, "select approval_status::text from product_prices where id = :i", i=price_id) == "PENDING":
            db.execute(text("select approve_price(:i, :a, true)"), {"i": price_id, **a})

    inward = _first(db, "select id from stock_inwards where inward_number = :n", n=GRN)
    if inward is None:
        inward = _one(db, "insert into stock_inwards (inward_number, supplier_id, destination_location_id, submitted_by, notes) values (:n, :s, :g, :a, :note) returning id",
                      n=GRN, s=supplier[0], g=godown, note=DEMO_NOTE + " Opening stock for the demonstration.", **a)
        for item in PRODUCTS:  # unit cost is left at 0: no supplier quotation is invented
            db.execute(text("insert into stock_inward_items (stock_inward_id, product_id, quantity_pieces) values (:i, :p, :q)"),
                       {"i": inward, "p": product_ids[item[0]], "q": item[8]})
    if _one(db, "select status::text from stock_inwards where id = :i", i=inward) == "PENDING":
        db.execute(text("select approve_stock_inward(:i, :a, true)"), {"i": inward, **a})  # posts the movements and balances through the ledger trigger

    db.execute(text("insert into app_settings (setting_key, setting_value, updated_by) values ('demo_data.v1', cast(:v as jsonb), :a) on conflict (setting_key) do nothing"),
               {"v": json.dumps({"version": 1, "marker": "names start with [DEMO], codes start with DEMO-", "productCodes": [p[0] for p in PRODUCTS], "stockInward": GRN}), "a": admin_id})
    return demo_counts(db)


def _ensure(db: Session, insert_sql: str, select_sql: str, **p):
    db.execute(text(insert_sql), p)
    return _one(db, select_sql, **p)


def demo_counts(db: Session) -> dict[str, int]:
    q = {
        "manufacturers": "select count(*) from manufacturers where name like '[DEMO]%'",
        "brands": "select count(*) from brands where name like '[DEMO]%'",
        "categories": "select count(*) from categories where name like '[DEMO]%'",
        "price_categories": "select count(*) from price_categories where name like '[DEMO]%'",
        "suppliers": "select count(*) from suppliers where name like '[DEMO]%'",
        "routes": "select count(*) from routes where route_name like '[DEMO]%'",
        "vehicles": "select count(*) from vehicles where registration_number like 'DEMO-%'",
        "stock_locations": "select count(*) from stock_locations where name like '[DEMO]%' or name = 'Main Godown'",
        "customer_users": "select count(*) from users where full_name like '[DEMO]%'",
        "customers": "select count(*) from customers where shop_name like '[DEMO]%'",
        "customer_route_assignments": "select count(*) from customer_route_assignments where customer_id in (select id from customers where shop_name like '[DEMO]%')",
        "products": "select count(*) from products where product_code like 'DEMO-%'",
        "products_approved": "select count(*) from products where product_code like 'DEMO-%' and status = 'APPROVED'",
        "packaging_options": "select count(*) from product_packaging_options where product_id in (select id from products where product_code like 'DEMO-%')",
        "product_prices_approved": "select count(*) from product_prices where approval_status = 'APPROVED' and effective_to is null and product_id in (select id from products where product_code like 'DEMO-%')",
        "stock_inwards": "select count(*) from stock_inwards where inward_number like 'DEMO-GRN-%'",
        "stock_inward_items": "select count(*) from stock_inward_items where stock_inward_id in (select id from stock_inwards where inward_number like 'DEMO-GRN-%')",
        "stock_approvals": "select count(*) from stock_approvals where stock_inward_id in (select id from stock_inwards where inward_number like 'DEMO-GRN-%')",
        "stock_movements": "select count(*) from stock_movements where reference_type = 'STOCK_INWARD' and reference_id in (select id from stock_inwards where inward_number like 'DEMO-GRN-%')",
        "stock_balances": "select count(*) from stock_balances where product_id in (select id from products where product_code like 'DEMO-%')",
        "stock_pieces_total": "select coalesce(sum(quantity_pieces), 0) from stock_balances where product_id in (select id from products where product_code like 'DEMO-%')",
        "app_settings": "select count(*) from app_settings where setting_key = 'demo_data.v1'",
    }
    return {k: int(_one(db, v)) for k, v in q.items()}
