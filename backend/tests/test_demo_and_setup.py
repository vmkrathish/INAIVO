import stat
import uuid

import pytest
from sqlalchemy import text
from sqlalchemy.exc import DBAPIError
from sqlalchemy.orm import Session

from app import cli
from app.core.db import session_factory
from app.demo_seed import PENDING_HASH, PRODUCTS, seed_demo, setup_agency
from app.services.catalogue import list_products
from tests.conftest import PW, _owner, hdr, login, osql
from tests.test_api_access import PROFILE

IDENTICAL_BEFORE_AND_AFTER = ("payments", "invoices", "orders", "collections", "wallet_accounts", "complaints", "hsn_tax_codes", "purchase_orders",
                              "salesman_settlements", "returns", "file_assets", "invoice_acknowledgements", "wallet_transactions", "shop_stock_movements")


def principal_of(user_id, role):
    from uuid import uuid4

    from app.security.permissions import ROLE_PERMISSIONS, Role
    from app.security.principal import Principal

    return Principal(user_id, role, uuid4(), "Test", frozenset(ROLE_PERMISSIONS[Role(role)]))


def session_as(user_id, role):
    db = session_factory()()
    db.info.update(user_id=user_id, role=role)
    return db


def count(db, sql: str) -> int:
    return int(db.execute(text(sql)).scalar())


# ---- demonstration data ---------------------------------------------------------------------------------------------------------------------
def test_seed_uses_the_workflows_creates_no_financial_records_and_is_idempotent(world):
    db = session_as(world.admin, "ADMIN")
    try:
        before = {t: count(db, f"select count(*) from {t}") for t in IDENTICAL_BEFORE_AND_AFTER}
        first = seed_demo(db, world.admin)
        audit_after_first = count(db, "select count(*) from audit_logs")
        second = seed_demo(db, world.admin)
        assert first == second, "a repeated seed must not change anything"
        assert count(db, "select count(*) from audit_logs") == audit_after_first, "nothing is redone, so nothing is re-audited"
        db.execute(text("set constraints all immediate"))  # the deferred packaging rules are checked now

        assert (first["products"], first["products_approved"], first["product_prices_approved"], first["stock_balances"]) == (5, 5, 5, 5)
        assert first["stock_pieces_total"] == sum(p[8] for p in PRODUCTS) == 1062
        assert (first["stock_inwards"], first["stock_approvals"], first["stock_inward_items"], first["stock_movements"]) == (1, 1, 5, 5)
        assert (first["manufacturers"], first["brands"], first["categories"], first["price_categories"], first["suppliers"], first["routes"],
                first["vehicles"], first["stock_locations"], first["customers"], first["customer_users"]) == (3, 5, 5, 3, 2, 3, 2, 3, 5, 5)
        # stock came only from the approval function, through the ledger, and the projection agrees with the ledger
        assert {tuple(r) for r in db.execute(text("select distinct movement_type, reference_type, created_by from stock_movements where reference_id in "
                                                  "(select id from stock_inwards where inward_number like 'DEMO-GRN-%')"))} == {("INWARD_APPROVED", "STOCK_INWARD", world.admin)}
        assert count(db, "select count(*) from v_reconciliation_discrepancies") == 0
        # nothing financial or legal was invented, and nothing can sign in
        assert {t: count(db, f"select count(*) from {t}") for t in IDENTICAL_BEFORE_AND_AFTER} == before
        assert count(db, "select count(*) from products where product_code like 'DEMO-%' and (hsn_code is not null or tax_rate <> 0 or image_file_id is not null)") == 0
        assert count(db, "select count(*) from users where full_name like '[DEMO]%' and status <> 'INACTIVE'") == 0
        assert db.execute(text("select count(*) from product_prices p join products r on r.id = p.product_id where r.product_code like 'DEMO-%' and p.approved_by is distinct from :a"),
                          {"a": world.admin}).scalar() == 0  # approved by the administrator, through approve_price
        assert db.execute(text("select setting_value ->> 'version' from app_settings where setting_key = 'demo_data.v1'")).scalar() == "1"

        from app.services.catalogue import order_units

        views = {p["product_code"]: p for p in list_products(db, principal_of(world.admin, "ADMIN"), search="DEMO-") if p["product_code"].startswith("DEMO-")}   # searched: the shared test database holds more than the 200 products one page lists
        amounts = {code: {u["unit_code"]: str(u["amount"]) for u in order_units(db, v["id"])} for code, v in views.items()}
        assert amounts["DEMO-001"] == {"CASE": "300.00", "HALF_CASE": "166.67", "QUARTER_CASE": "100.00", "PIECE": "33.33"}  # the 9 / 5 / 3 / 1 example
        assert amounts["DEMO-003"] == {"CASE": "410.00", "HALF_CASE": "205.00", "QUARTER_CASE": "102.50", "PIECE": "17.08"}  # 410 / 24 is not exact: rounded once, per line
        assert amounts["DEMO-004"] == {"CASE": "475.50", "HALF_CASE": "237.75", "PIECE": "47.55"}  # no quarter case for this product
        assert set(amounts) == {p[0] for p in PRODUCTS}
        d1 = views["DEMO-001"]  # the catalogue presentation: pieces per case, piece MRP, case MRP, retailer price per case
        assert (d1["pieces_per_case"], str(d1["piece_mrp"]), str(d1["case_mrp"]), str(d1["retailer_case_price"])) == (9, "40.00", "360.00", "300.00")
        assert (d1["brand"], d1["category"], d1["manufacturer"]) == ("[DEMO] Sparkle", "[DEMO] Soft drinks", "[DEMO] Riverbend Beverages (fictional)")
    finally:
        db.rollback()
        db.close()


def test_only_an_administrator_can_run_the_seed(world):
    db = session_as(world.office, "OFFICE_STAFF")
    try:
        with pytest.raises(DBAPIError, match="administrator approval required"):
            seed_demo(db, world.office)  # staff may propose products, but the approval functions refuse anyone who is not the administrator
    finally:
        db.rollback()
        db.close()


# ---- agency profile -------------------------------------------------------------------------------------------------------------------------
def test_agency_setup_never_overwrites_and_keeps_the_owner_name(world):
    db = session_as(world.admin, "ADMIN")
    try:
        setup_agency(db, world.admin, "Setup Test Agency", "Setup Owner")
        assert setup_agency(db, world.admin, "Different", "Someone Else") is False
        assert db.execute(text("select owner_name from agency_profile where id = 1")).scalar() is not None
    finally:
        db.rollback()
        db.close()


def test_a_profile_with_blank_unknown_fields_can_still_be_read(client, world):
    admin = login(client, world.users["admin"])["accessToken"]
    assert client.put("/api/v1/agency/profile", headers=hdr(admin), json=PROFILE).status_code == 200
    osql("update agency_profile set legal_name = '', address_line1 = '', city = '', state = '', postal_code = '', phone = '', email = '' where id = 1")
    try:
        r = client.get("/api/v1/agency/profile", headers=hdr(admin))
        assert r.status_code == 200, r.text  # used to fail response validation: the OUTPUT re-applied the strict INPUT rules
        assert r.json()["addressLine1"] == "" and r.json()["city"] == "" and r.json()["displayName"] == PROFILE["displayName"]
        # the mandatory fields are enforced on save, and whatever is provided must be valid
        assert client.put("/api/v1/agency/profile", headers=hdr(admin), json={"displayName": "Only a name"}).status_code == 422
        assert client.put("/api/v1/agency/profile", headers=hdr(admin), json={"displayName": "x", "phone": "123"}).status_code == 422
        assert client.put("/api/v1/agency/profile", headers=hdr(admin), json={"displayName": "x", "email": "not-an-email"}).status_code == 422
        assert client.put("/api/v1/agency/profile", headers=hdr(admin), json={"displayName": ""}).status_code == 422
    finally:
        assert client.put("/api/v1/agency/profile", headers=hdr(admin), json=PROFILE).status_code == 200


# ---- catalogue: names and a detail endpoint ---------------------------------------------------------------------------------------------------
def test_catalogue_lists_names_and_opens_one_product(client, world):
    m = osql("insert into manufacturers (name) values (:n) returning id", n=f"Maker {world.s}")[0][0]
    b = osql("insert into brands (name, manufacturer_id) values (:n, :m) returning id", n=f"Brand {world.s}", m=m)[0][0]
    osql("update products set brand_id = :b, manufacturer_id = :m where id = :p", b=b, m=m, p=world.product)
    pending = world.new_product(approved=False)
    code = osql("select product_code from products where id = :p", p=world.product)[0][0]   # the list is paged and ordered by name; every test product is called "Sample product", so look this one up by its own code
    for who in ("cust_user1", "salesman", "office", "admin"):
        token = login(client, world.users[who])["accessToken"]
        mine = next(i for i in client.get("/api/v1/products", headers=hdr(token), params={"search": code}).json() if i["id"] == str(world.product))
        one = client.get(f"/api/v1/products/{world.product}", headers=hdr(token))
        assert one.status_code == 200 and one.json() == mine, who
        assert (one.json()["brand"], one.json()["manufacturer"], one.json()["category"]) == (f"Brand {world.s}", f"Maker {world.s}", f"Test Category {world.s}")
        # a pending product reveals nothing to shops and salesmen; the people who manage the catalogue can open it
        assert client.get(f"/api/v1/products/{pending}", headers=hdr(token)).status_code == (200 if who in ("office", "admin") else 404), who
        assert client.get(f"/api/v1/products/{uuid.uuid4()}", headers=hdr(token)).status_code == 404
        assert client.get("/api/v1/products/not-a-uuid", headers=hdr(token)).status_code == 422
    assert client.get(f"/api/v1/products/{world.product}").status_code == 401


# ---- passwords ----------------------------------------------------------------------------------------------------------------------------------
def test_initial_password_is_one_time_private_and_never_printed(client, tmp_path, capsys):
    phone = "8" + str(uuid.uuid4().int)[:9]
    osql("insert into users (full_name, phone, password_hash, role) values ('Bootstrap Admin', :p, :h, 'ADMIN')", p=phone, h=PENDING_HASH)
    assert client.post("/api/v1/auth/login", json={"identifier": phone, "password": "anything-at-all-123"}).status_code == 401  # nobody can sign in with the placeholder
    out = tmp_path / "private" / "admin.txt"
    assert cli.main(["cli", "set-initial-password", "--phone", phone, "--generate-to", str(out)]) == 0
    printed = capsys.readouterr().out
    password = out.read_text().strip()
    assert len(password) >= 24 and password not in printed
    assert stat.S_IMODE(out.stat().st_mode) == 0o600 and stat.S_IMODE(out.parent.stat().st_mode) == 0o700
    assert osql("select password_hash from users where phone = :p", p=phone)[0][0].startswith("$argon2id$")
    body = login(client, phone, password)  # the real sign-in endpoint
    assert body["user"]["role"] == "ADMIN" and "user:create:staff" in body["user"]["permissions"]
    other = tmp_path / "other.txt"
    assert cli.main(["cli", "set-initial-password", "--phone", phone, "--generate-to", str(other)]) == 1  # one time only
    assert not other.exists()
    assert cli.main(["cli", "set-initial-password", "--phone", phone, "--generate-to", str(out)]) == 1  # an existing file is never overwritten
    assert out.read_text().strip() == password and login(client, phone, password)["user"]["role"] == "ADMIN"


def test_cli_reset_accepts_six_characters_and_rejects_five(client, world):
    phone = world.users["office"]
    with Session(_owner) as s:
        with pytest.raises(ValueError, match="Password must contain at least 6 characters."):
            cli.reset_password(s, phone, "12345")
        assert cli.reset_password(s, phone, "srs@2006") is True
    assert login(client, phone, "srs@2006")["user"]["role"] == "OFFICE_STAFF"


def test_reset_password_unlocks_ends_sessions_and_enforces_length(client, world):
    phone = world.users["office"]
    old = login(client, phone)
    with Session(_owner) as s:
        with pytest.raises(ValueError):
            cli.reset_password(s, phone, "short")
        assert cli.reset_password(s, phone, "a-brand-new-password-1") is True
        assert cli.reset_password(s, "0000000000", "a-brand-new-password-1") is False
    assert client.post("/api/v1/auth/login", json={"identifier": phone, "password": PW}).status_code == 401
    assert login(client, phone, "a-brand-new-password-1")["user"]["role"] == "OFFICE_STAFF"
    assert client.post("/api/v1/auth/refresh", json={"refreshToken": old["refreshToken"]}).status_code == 401


def test_seed_accepts_the_old_or_new_godown_name_and_the_rename_keeps_the_same_row(world):
    """Migration 0039 renames '[DEMO] Main godown' to 'Main Godown' on the SAME row. The seed finds the godown under either name and never adds a second one.
    Everything runs in one transaction that is rolled back, so no demo rows are left for other tests."""
    import os
    db = session_as(world.admin, "ADMIN")
    q = lambda sql, **kw: db.execute(text(sql), kw).fetchall()
    try:
        seed_demo(db, world.admin)
        gid = q("select id from stock_locations where location_type = 'GODOWN' and name in ('Main Godown', '[DEMO] Main godown')")[0][0]
        db.execute(text("update stock_locations set name = '[DEMO] Main godown' where id = :i"), {"i": gid})          # an older database
        before = q("select count(*) from stock_balances where stock_location_id = :i", i=gid)[0][0]
        sql = open(os.path.join(os.path.dirname(__file__), "..", "alembic", "proposed", "0039_rename_main_godown.up.sql"), encoding="utf-8").read()
        sql = sql.replace("e603fd3f-8eaf-4013-ac5e-f58bb784e632", str(gid))
        db.execute(text(sql)); db.execute(text(sql))                                                                    # running it twice changes nothing more
        assert q("select name from stock_locations where id = :i", i=gid)[0][0] == "Main Godown"
        assert q("select count(*) from stock_balances where stock_location_id = :i", i=gid)[0][0] == before      # balances stay on the same id
        seed_demo(db, world.admin)                                                                                          # the seed accepts the new name
        db.execute(text("update stock_locations set name = '[DEMO] Main godown' where id = :i"), {"i": gid})
        seed_demo(db, world.admin)                                                                                          # ...and the old one
        assert q("select count(*) from stock_locations where location_type = 'GODOWN' and name in ('Main Godown', '[DEMO] Main godown')")[0][0] == 1
    finally:
        db.rollback()
        db.close()
