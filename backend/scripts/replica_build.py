"""Build the disposable local replica database `inaivo_replica` from sanitized production rows.

    cd backend && python3 scripts/replica_build.py <data_dir> <password_file>

* <data_dir> holds data_a.json / data_b.json / data_c.json: rows that were masked INSIDE the SELECT that read them (no original name, phone, address,
  GSTIN, bank or UPI value ever left the hosted database). This script never connects to the hosted project.
* Every connection goes through app.core.replica_guard first; anything that is not localhost + `inaivo_replica*` is refused.
* The schema is the working-tree chain (alembic head + the proposed migrations in the same order as tests/conftest.py).
* Rows are loaded with the original primary keys and foreign keys; foreign keys are then checked explicitly (no orphan may remain).
* Local-only sign-in: ONE random password is generated for the replica's Administrator, Office staff and Salesman users; it is written
  to <password_file> (mode 600) and never printed. Every other replica user cannot sign in ('!replica-no-login')."""
from __future__ import annotations

import json
import os
import secrets
import subprocess
import sys

HERE = os.path.dirname(os.path.abspath(__file__))
BACKEND = os.path.dirname(HERE)
sys.path.insert(0, BACKEND)

from app.core.replica_guard import assert_local_replica_url  # noqa: E402

DB = "inaivo_replica"
OWNER_URL = f"postgresql+psycopg://inaivo_owner:owner_pw@localhost:5432/{DB}"
APP_URL = f"postgresql+psycopg://inaivo_app:app_pw@localhost:5432/{DB}"
SUPER_DSN = f"postgresql://{os.environ.get('USER', 'postgres')}@localhost:5432/{DB}"   # local superuser: only for the data load (session_replication_role)
PROPOSED = os.path.join(BACKEND, "alembic", "proposed")
CHAIN = ["0008_route_scope_and_shop_location", "0011_agency_address_detail", "0012_inventory", "0013_sales_orders", "0014_requests", "0015_invoices",
         "0017_upi_payee_name", "0018_invoice_share_live_agency", "0019_customer_features", "0020_purge_inactive_product", "0021_routes_management",
         "0022_route_dispatch", "0023_purge_demo_customer", "0027_invoice_case_piece_qty", "0029_discounts_payments_policy", "0030_manual_hsn_code",
         "0032_drop_distributor_price", "0034_brand_controls_classification", "0035_password_reset_requests", "0036_product_field_approval",
         "0037_staff_guard_followup", "0038_agency_bank_details", "0039_rename_main_godown", "0040_gst_inclusive_pricing",
         "0041_invoice_snapshot_bank_details", "0042_master_visibility_admin_availability", "0043_payments_foundation", "0044_delivery_workflow",
         "0045_settings_validation", "0046_delivery_semantics", "0047_order_reminders_redelivery", "0048_revoke_rls_auto_enable_execute",
         "0049_pin_rls_helper_search_path", "0050_revoke_invoice_customer_outstanding_execute", "0051_revoke_app_setting_execute",
         "0052_guard_reminder_runners", "0053_restrict_purge_functions", "0055_retire_purge_functions"]
# Parents before children (the load also runs with FK triggers off, then checks every FK explicitly).
LOAD_ORDER = ["users", "vehicles", "routes", "manufacturers", "categories", "brands", "products", "customers", "customer_route_assignments",
              "wallet_accounts", "salesman_route_assignments", "agency_profile", "app_settings", "invoices", "invoice_versions", "invoice_items"]


def psql(db: str, sql: str, *, super_: bool = True) -> str:
    out = subprocess.run(["psql", "-X", "-v", "ON_ERROR_STOP=1", "-At", "-d", db, "-c", sql], capture_output=True, text=True)
    if out.returncode:
        raise SystemExit("psql failed: " + out.stderr.strip()[:400])
    return out.stdout.strip()


def build(data_dir: str, password_file: str) -> None:
    for u in (OWNER_URL, APP_URL, SUPER_DSN):
        assert_local_replica_url(u)
    os.environ.update(ENV="development", DATABASE_URL=APP_URL, MIGRATION_DATABASE_URL=OWNER_URL, SUPABASE_URL="", SUPABASE_SERVICE_ROLE_KEY="",
                      JWT_SECRET=secrets.token_urlsafe(48), RATE_LIMIT_ENABLED="false")
    # 1. database (disposable: dropped and recreated; the name was just verified to start with inaivo_replica)
    psql("postgres", f"drop database if exists {DB}")
    psql("postgres", f"create database {DB} owner inaivo_owner")
    psql(DB, "create extension if not exists btree_gist; alter schema public owner to inaivo_owner; grant usage on schema public to inaivo_app")
    # 2. schema: alembic head, then the proposed chain
    from alembic import command
    from alembic.config import Config
    from sqlalchemy import create_engine, text
    cfg = Config(os.path.join(BACKEND, "alembic.ini"))
    cfg.set_main_option("script_location", os.path.join(BACKEND, "alembic"))
    command.upgrade(cfg, "head")
    owner = create_engine(OWNER_URL)
    for name in CHAIN:
        raw = owner.raw_connection()
        try:
            raw.cursor().execute(open(os.path.join(PROPOSED, name + ".up.sql"), encoding="utf-8").read())
            raw.commit()
        finally:
            raw.close()
    # 3. data (superuser, FK triggers off for the load only; foreign keys are verified below)
    import psycopg
    rows: dict = {}
    for f in ("data_a.json", "data_b.json", "data_c.json"):
        rows.update(json.load(open(os.path.join(data_dir, f), encoding="utf-8")))
    counts = {}
    with psycopg.connect(SUPER_DSN, autocommit=False) as c:
        cur = c.cursor()
        cur.execute("set session_replication_role = replica")
        for t in LOAD_ORDER:
            data = rows.get(t) or []
            cur.execute(f"insert into public.{t} select * from jsonb_populate_recordset(null::public.{t}, %s::jsonb)", (json.dumps(data),))
            counts[t] = cur.rowcount
        cur.execute("set session_replication_role = origin")
        # 4. explicit FK verification on the loaded tables
        cur.execute("""select c.conrelid::regclass::text, c.confrelid::regclass::text,
                              (select string_agg(format('t.%I = r.%I', a.attname, b.attname), ' and ' order by k.ord)
                                 from unnest(c.conkey, c.confkey) with ordinality k(ck, fk, ord)
                                 join pg_attribute a on a.attrelid = c.conrelid and a.attnum = k.ck
                                 join pg_attribute b on b.attrelid = c.confrelid and b.attnum = k.fk),
                              (select string_agg(format('t.%I is not null', a.attname), ' and ')
                                 from unnest(c.conkey) ck join pg_attribute a on a.attrelid = c.conrelid and a.attnum = ck)
                         from pg_constraint c where c.contype = 'f' and c.connamespace = 'public'::regnamespace""")
        orphans = []
        for child, parent, on, notnull in cur.fetchall():
            if child.split(".")[-1] not in LOAD_ORDER:
                continue
            cur2 = c.cursor()
            cur2.execute(f"select count(*) from {child} t where {notnull} and not exists (select 1 from {parent} r where {on})")
            n = cur2.fetchone()[0]
            if n:
                orphans.append((child, parent, n))
        if orphans:
            c.rollback()
            raise SystemExit(f"orphan foreign keys, nothing committed: {orphans}")
        # 5. local-only sign-in for three roles (never the production hashes: none were copied)
        from app.security.passwords import hash_password
        pw = secrets.token_urlsafe(12) + "Aa1!"
        h = hash_password(pw)
        for phone in ("9000000001", "9000000002", "9000000004"):     # Administrator, Office staff, Salesman
            cur.execute("update public.users set password_hash = %s where phone = %s", (h, phone))
        c.commit()
    fd = os.open(password_file, os.O_WRONLY | os.O_CREAT | os.O_TRUNC, 0o600)
    with os.fdopen(fd, "w") as fh:
        fh.write("LOCAL REPLICA ONLY - these sign-ins work only against the local inaivo_replica database.\n"
                 f"password (all three): {pw}\nadministrator phone: 9000000001\noffice staff phone: 9000000002\nsalesman phone: 9000000004\n")
    print(json.dumps({"database": DB, "loaded": counts}, indent=1))


if __name__ == "__main__":
    if len(sys.argv) != 3:
        raise SystemExit(__doc__)
    build(sys.argv[1], sys.argv[2])
