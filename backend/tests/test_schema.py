import pytest
from sqlalchemy.exc import IntegrityError

from tests.conftest import app_conn, osql, run

EXPECTED_TABLES = 101  # + line_sales (proposed X1: the salesman's on-the-spot bills); + data_reset_log (proposed V5: who reset the records, when and why); + order_drafts and order_draft_lines (proposed D1: a creator's saved order carts, no order until submitted); + order_discount_requests (proposed W1: office discount requests, admin decision); + order_billing_internal and p1_invoice_permit and order_rejection (proposed P1: staff-only billing record; invoicing permit nobody but the owner can write; rejection reason readable by creator and staff); + order_reminders (proposed 0047); + delivery_attempts, delivery_attempt_items, delivery_events (proposed 0044); + password_reset_requests and password_reset_codes (proposed 0035); + 6 route-dispatch tables (proposed 0022); route_stops (proposed 0021) + 62 application tables + status_transitions + stock_adjustments (proposed 0012) + invoice_day_counters and invoice_share_links (proposed 0015), applied by the test setup


def test_schema_is_installed_and_single_agency():
    tables = {r[0] for r in osql("select tablename from pg_tables where schemaname = 'public' and tablename <> 'alembic_version'")}
    from tests.conftest import IDENTITY_MODE
    assert len(tables) == EXPECTED_TABLES + (0 if IDENTITY_MODE == 'off' else 3)   # + identity_keys, identity_config and identity_nonce (proposed ID1: signing keys and the compat/strict switch, owner-only)
    for required in ("agency_profile", "users", "customers", "stock_movements", "stock_balances", "wallet_transactions", "invoice_versions",
                     "file_assets", "idempotency_keys", "outbox_events", "device_tokens", "notification_deliveries"):
        assert required in tables
    for gone in ("agencies", "tenants", "platform_admins", "subscriptions"):
        assert gone not in tables


def test_no_multi_tenant_concepts_anywhere():
    cols = osql("select table_name, column_name from information_schema.columns where table_schema = 'public' and "
                "(column_name ilike '%tenant%' or column_name = 'agency_id')")
    assert cols == []
    roles = [r[0] for r in osql("select unnest(enum_range(null::user_role))::text")]
    assert roles == ["ADMIN", "OFFICE_STAFF", "SALESMAN", "CUSTOMER"]


def test_every_table_has_row_level_security_and_no_public_api_access():
    off = osql("select tablename from pg_tables where schemaname = 'public' and not rowsecurity")
    assert off == []
    if osql("select 1 from pg_roles where rolname in ('anon','authenticated')"):
        for role in ("anon", "authenticated"):
            n = osql("select count(*) from pg_class c join pg_namespace n on n.oid = c.relnamespace where n.nspname = 'public' and c.relkind in ('r','v') "
                     "and has_table_privilege(:r, c.oid, 'select,insert,update,delete')", r=role)[0][0]
            assert n == 0, role
    runtime = osql("select rolsuper, rolbypassrls from pg_roles where rolname = 'inaivo_app'")[0]
    assert tuple(runtime) == (False, False)


def test_every_searched_foreign_key_is_indexed():
    """Accountability columns (created_by, approved_by, ...) are deliberately unindexed; every other foreign key must be indexed."""
    rows = osql("""
      select c.conrelid::regclass::text as tbl, (select string_agg(a.attname, ',' order by a.attname) from pg_attribute a where a.attrelid = c.conrelid and a.attnum = any(c.conkey)) as cols
      from pg_constraint c
      where c.contype = 'f' and c.connamespace = 'public'::regnamespace and not exists (
        select 1 from pg_index i where i.indrelid = c.conrelid and (i.indkey::int2[])[0:array_length(c.conkey,1)-1] = c.conkey)""")
    exempt_suffix = ("_by", "assigned_to")
    exempt = {("agency_profile", "logo_file_id"), ("products", "image_file_id"), ("invoices", "current_version_id,id")}   # columns are listed alphabetically. The FK (id, current_version_id): id is the primary key, so the PK index already finds the single row; a second index would only cost writes
    gaps = [tuple(r) for r in rows if not r[1].endswith(exempt_suffix) and tuple(r) not in exempt]
    assert gaps == [], gaps


def test_money_and_quantity_types():
    money = osql("select table_name, column_name, data_type from information_schema.columns where table_schema = 'public' and "
                 "(column_name in ('amount','subtotal','grand_total','full_case_price','balance') or column_name like '%_total')")
    assert money and all(r[2] == "numeric" for r in money), [r for r in money if r[2] != "numeric"]
    qty = osql("select data_type from information_schema.columns where table_name = 'stock_movements' and column_name = 'quantity_delta_pieces'")
    assert qty[0][0] == "bigint"
    ts = osql("select count(*) from information_schema.columns where table_schema = 'public' and column_name like '%\\_at' and data_type <> 'timestamp with time zone'")
    assert ts[0][0] == 0


def test_circular_dependency_is_resolved_by_a_composite_deferred_foreign_key(world):
    with app_conn(user_id=world.admin, role="ADMIN") as c:
        inv = run(c, "insert into invoices (invoice_number, customer_id, created_by) values ('T-1', :cu, :u) returning id", cu=world.cust1, u=world.admin)[0][0]
        other = run(c, "insert into invoices (invoice_number, customer_id, created_by) values ('T-2', :cu, :u) returning id", cu=world.cust1, u=world.admin)[0][0]
        ver = run(c, "insert into invoice_versions (invoice_id, version_number, subtotal, grand_total, created_by) values (:i, 1, 10, 10, :u) returning id", i=inv, u=world.admin)[0][0]
        run(c, "update invoices set current_version_id = :v where id = :i", v=ver, i=inv)
        c.exec_driver_sql("set constraints all immediate")  # the right pairing is accepted
        with pytest.raises(IntegrityError):  # a version of invoice 1 cannot be the current version of invoice 2
            run(c, "update invoices set current_version_id = :v where id = :i", v=ver, i=other)


def test_no_function_is_executable_by_public_or_the_supabase_api_roles():
    """PUBLIC execute is what anon and authenticated inherit on Supabase; this runs everywhere, including databases without those roles."""
    rows = osql("select p.proname from pg_proc p where p.pronamespace = 'public'::regnamespace and p.proname <> 'rls_auto_enable' "
                "and not exists (select 1 from pg_depend d where d.objid = p.oid and d.deptype = 'e') "
                "and has_function_privilege('public', p.oid, 'execute')")
    assert [r[0] for r in rows] == []
