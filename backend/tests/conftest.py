"""Test harness. Real PostgreSQL with two roles: the owner (migrations, fixtures) and the restricted runtime role `inaivo_app`
(subject to row-level security). This database is disposable and wiped on every run; nothing here ever touches Supabase.
Override the defaults with TEST_DATABASE_URL / TEST_MIGRATION_DATABASE_URL (throw-away credentials for a local test database only)."""
import os
import random
import tempfile
import uuid
from contextlib import contextmanager

APP_URL = os.environ.get("TEST_DATABASE_URL", "postgresql+psycopg://inaivo_app:app_pw@localhost:5432/inaivo_test")
OWNER_URL = os.environ.get("TEST_MIGRATION_DATABASE_URL", "postgresql+psycopg://inaivo_owner:owner_pw@localhost:5432/inaivo_test")
os.environ.update(DATABASE_URL=APP_URL, MIGRATION_DATABASE_URL=OWNER_URL, ENV="test", RATE_LIMIT_ENABLED="false", DIRECT_ROUTE_SALES_ENABLED="true",   # the historical direct-sale suites run with the switch on; B1 tests switch it off explicitly
                  JWT_SECRET="test-only-" + "k" * 48, CORS_ORIGINS="http://localhost:5173", SUPABASE_URL="https://example-project.supabase.test",
                  SUPABASE_SERVICE_ROLE_KEY="test-service-key-not-real")

# Signed database identity (ID1/ID2). INAIVO_TEST_IDENTITY: strict (default: ID1 + ID2, signed contexts only) | compat (ID1 only, backend signs) |
# compat-unsigned (ID1 only, backend still sends the old settings: an old backend against the new database) | off (no ID migration at all: the original behaviour).
IDENTITY_MODE = os.environ.get("INAIVO_TEST_IDENTITY", "strict")
TEST_IDENTITY_KEY = "7e" * 32            # a throw-away key for the disposable test database only
if IDENTITY_MODE in ("strict", "compat"):
    os.environ.update(IDENTITY_SIGNING_KEY=TEST_IDENTITY_KEY, IDENTITY_KEY_ID="1")
else:
    os.environ.pop("IDENTITY_SIGNING_KEY", None)

import pytest  # noqa: E402
from alembic import command  # noqa: E402
from alembic.config import Config  # noqa: E402
from fastapi.testclient import TestClient  # noqa: E402
from sqlalchemy import create_engine, text  # noqa: E402

from app.core.db import engine as app_engine  # noqa: E402
from app.core.ratelimit import limiter  # noqa: E402
from app.main import app  # noqa: E402
from app.security import identity as _identity  # noqa: E402
from app.security.passwords import hash_password  # noqa: E402

PW = "correct-horse-battery"
PW_HASH = hash_password(PW)  # one hash reused for every fixture user (the password is the same)
_owner = create_engine(OWNER_URL)


def _alembic() -> Config:
    here = os.path.dirname(__file__)
    cfg = Config(os.path.join(here, "..", "alembic.ini"))
    cfg.set_main_option("script_location", os.path.join(here, "..", "alembic"))
    return cfg


# INAIVO_TEST_MIRROR=1 builds the PRODUCTION-EQUIVALENT schema (verified read-only against Supabase on 2026-12-16): 0007 applied before 0013 (as production did),
# and 0018, 0042, 0055, 0057, 0058, 0059, 0060, 0062 NOT applied (production has none of them). Everything else is unchanged.
MIRROR = os.environ.get("INAIVO_TEST_MIRROR") == "1"
NO_P1 = os.environ.get("INAIVO_TEST_NO_P1") == "1"   # evidence run only: the database WITHOUT any P1 migration (P1 tests then fail/skip by design; they are not part of the comparison)
_P1_UP = ["P1_order_preparation_discount.up.sql", "P1b_order_fulfil_prepared.up.sql", "W1_discount_approval.up.sql", "D1_order_drafts.up.sql", "D2_pending_payment_flag.up.sql", "D3_order_draft_customer_state.up.sql", "E1_order_edit_and_lock.up.sql", "E2_salesman_route_order_visibility.up.sql", "E3_salesman_all_routes.up.sql", "V1_vehicle_salesmen_history.up.sql", "V2_dispatch_stock.up.sql", "V3_collections.up.sql", "V4_upi_reference_optional.up.sql", "V5_data_reset.up.sql", "V6_payment_rules.up.sql", "V7_dispatch_auto_finish.up.sql", "V8_daily_delivery_number.up.sql", "V9_one_waiting_payment.up.sql", "V10_reset_parts.up.sql", "X1_line_sales.up.sql", "X2_full_date_numbers.up.sql", "X3_shop_name_check.up.sql", "X4_return_credit_inspection.up.sql", "X5_payment_caps.up.sql", "H1_help_desk.up.sql"]   # prepared (not numbered, not executed in production); applied last in both modes
_P1_DOWN = ["H1_help_desk.down.sql", "X5_payment_caps.down.sql", "X4_return_credit_inspection.down.sql", "X3_shop_name_check.down.sql", "X2_full_date_numbers.down.sql", "X1_line_sales.down.sql", "V10_reset_parts.down.sql", "V9_one_waiting_payment.down.sql", "V8_daily_delivery_number.down.sql", "V7_dispatch_auto_finish.down.sql", "V6_payment_rules.down.sql", "V5_data_reset.down.sql", "V4_upi_reference_optional.down.sql", "V3_collections.down.sql", "V2_dispatch_stock.down.sql", "V1_vehicle_salesmen_history.down.sql", "E3_salesman_all_routes.down.sql", "E2_salesman_route_order_visibility.down.sql", "E1_order_edit_and_lock.down.sql", "D3_order_draft_customer_state.down.sql", "D2_pending_payment_flag.down.sql", "D1_order_drafts.down.sql", "W1_discount_approval.down.sql", "P1b_order_fulfil_prepared.down.sql", "P1_order_preparation_discount.down.sql"]
PROPOSED = os.environ.get("INAIVO_TEST_PROPOSED") == "1"  # also apply the proposed (not yet live) migration 0006
_PROPOSED_SQL = os.path.join(os.path.dirname(__file__), "..", "alembic", "proposed", "0007_function_search_path.up.sql")
_PROPOSED_DIR = os.path.join(os.path.dirname(__file__), "..", "alembic", "proposed")
# 0008 (route scope ALL/SPECIFIC and shop coordinates) is what the application code under test needs, so the suite always applies it. It is still only
# *proposed*: not in alembic/versions/, so `alembic upgrade head` against the live project cannot apply it before the owner approves.
_FEATURE_SQL = os.path.join(_PROPOSED_DIR, "0008_route_scope_and_shop_location.up.sql")


def _table_exists(name: str) -> bool:
    with _owner.begin() as c:
        return c.execute(text("select to_regclass(:n) is not null"), {"n": "public." + name}).scalar()


def _function_exists(name: str) -> bool:
    with _owner.begin() as c:
        return c.execute(text("select exists (select 1 from pg_proc where proname = :n)"), {"n": name}).scalar()


def _column_exists(table: str, column: str) -> bool:
    with _owner.begin() as c:
        return bool(c.execute(text("select 1 from information_schema.columns where table_schema = 'public' and table_name = :t and column_name = :c"), {"t": table, "c": column}).first())


def _run_sql(sql: str) -> None:
    raw = _owner.raw_connection()
    try:
        raw.cursor().execute(sql)
        raw.commit()
    finally:
        raw.close()


@pytest.fixture(scope="session", autouse=True)
def migrated():
    if os.environ.get("INAIVO_TEST_NO_MIGRATE") == "1":   # compatibility audits: the database was built to an exact migration level beforehand and must not be touched
        yield
        return
    cfg = _alembic()
    # 0015 (invoices) sits on top of the proposed chain: test data is cleared, then its own DOWN script runs (exercising the rollback path on every run).
    _run_sql("do $$ begin if to_regclass('public.line_sales') is not null then delete from line_sales; end if; end $$")
    for _f in _P1_DOWN:   # P1 sits on top of everything: rolled back first (exercises its rollback on every run; no-op when the files do not exist yet)
        _pth = os.path.join(os.path.dirname(__file__), "..", "alembic", "proposed", _f)
        if os.path.exists(_pth) and _table_exists("orders"):
            _run_sql("set local inaivo.p1_down_force = 'on';\n" + open(_pth, encoding="utf-8").read())   # test data only: the rollbacks refuse while orders use the flow
    if _table_exists("invoice_share_links"):
        if _column_exists("customer_requests", "alt_phone"):   # 0059 (customer requests workflow) is the newest of all: rolled back first (test data only: its guard has no override)
            _run_sql("delete from customer_request_events where event in ('RETURNED', 'EDITED', 'RESUBMITTED'); delete from customer_request_events where request_id in (select id from customer_requests where status = 'RETURNED'); delete from customer_requests where status = 'RETURNED'")
            _run_sql(open(os.path.join(_PROPOSED_DIR, "0059_requests_workflow.down.sql"), encoding="utf-8").read())
        _run_sql(open(os.path.join(_PROPOSED_DIR, "0062_low_stock_threshold_range.down.sql"), encoding="utf-8").read())   # 0062 (low-stock range) is the newest: rolled back first
        _run_sql(open(os.path.join(_PROPOSED_DIR, "0060_product_level_category.down.sql"), encoding="utf-8").read())   # 0060 (product-level category) is the newest of all: rolled back first (function bodies only)
        _run_sql(open(os.path.join(_PROPOSED_DIR, "0058_drop_agency_tax_enabled.down.sql"), encoding="utf-8").read())   # 0058 / 0057 (invoice tax switch removal) are the newest: rolled back first
        _run_sql(open(os.path.join(_PROPOSED_DIR, "0057_remove_invoice_tax_switch.down.sql"), encoding="utf-8").read())
        _run_sql(open(os.path.join(_PROPOSED_DIR, "0056_delivery_collection.down.sql"), encoding="utf-8").read())   # 0056 (one function) is the newest: rolled back first
        _run_sql(open(os.path.join(_PROPOSED_DIR, "0055_retire_purge_functions.down.sql"), encoding="utf-8").read())   # 0055 (a no-op rollback: the functions stay retired)
        _run_sql(open(os.path.join(_PROPOSED_DIR, "0053_restrict_purge_functions.down.sql"), encoding="utf-8").read())   # 0053 first (re-grants EXECUTE on the purge functions; idempotent)
        _run_sql(open(os.path.join(_PROPOSED_DIR, "0052_guard_reminder_runners.down.sql"), encoding="utf-8").read())   # 0052 / 0051 / 0050 first (reverse order; each idempotent)
        _run_sql(open(os.path.join(_PROPOSED_DIR, "0051_revoke_app_setting_execute.down.sql"), encoding="utf-8").read())   # 0051 / 0050 first (re-grant EXECUTE; idempotent)
        _run_sql(open(os.path.join(_PROPOSED_DIR, "0050_revoke_invoice_customer_outstanding_execute.down.sql"), encoding="utf-8").read())   # 0050 first (re-grants EXECUTE; idempotent)
        _run_sql(open(os.path.join(_PROPOSED_DIR, "0049_pin_rls_helper_search_path.down.sql"), encoding="utf-8").read())   # 0049 / 0048 sit on top of 0047: rolled back first (both idempotent)
        _run_sql(open(os.path.join(_PROPOSED_DIR, "0048_revoke_rls_auto_enable_execute.down.sql"), encoding="utf-8").read())
        if _table_exists("delivery_attempts"):   # test data only: the 0044 / 0046 / 0047 rollbacks have no override and refuse while any delivery history exists
            _run_sql("truncate delivery_attempt_items, delivery_attempts, delivery_events, delivery_reminders, delivery_items, deliveries cascade")
        if _table_exists("order_reminders"):
            _run_sql("truncate order_reminders")
        if _column_exists("deliveries", "previous_delivery_id"):   # 0047 (order reminders, re-delivery) sits on top of 0046: rolled back first
            _run_sql(open(os.path.join(_PROPOSED_DIR, "0047_order_reminders_redelivery.down.sql"), encoding="utf-8").read())
        if _column_exists("deliveries", "closure_kind"):   # 0046 (delivery semantics) sits on top of 0045: rolled back first (its guard has no override; test data was cleared above)
            _run_sql(open(os.path.join(_PROPOSED_DIR, "0046_delivery_semantics.down.sql"), encoding="utf-8").read())
        if _function_exists("app_settings_validate"):   # 0045 (settings validation) sits on top of 0044: rolled back first
            _run_sql(open(os.path.join(_PROPOSED_DIR, "0045_settings_validation.down.sql"), encoding="utf-8").read())
        if _table_exists("delivery_attempts"):   # 0044 (delivery workflow) sits on top of 0043: rolled back first (its guard has no override; test data was cleared above)
            _run_sql(open(os.path.join(_PROPOSED_DIR, "0044_delivery_workflow.down.sql"), encoding="utf-8").read())
        if _table_exists("payment_events"):   # 0043 (payments foundation) sits on top of everything: its rollback runs first (test payment data is cleared first; the rollback itself has no override)
            _run_sql("truncate payment_events, payment_reversals, payment_allocations, payments cascade")   # test data only: the 0043 rollback has no override and refuses while any payment history exists
            _run_sql(open(os.path.join(_PROPOSED_DIR, "0043_payments_foundation.down.sql"), encoding="utf-8").read())
        _run_sql(open(os.path.join(_PROPOSED_DIR, "0042_master_visibility_admin_availability.down.sql"), encoding="utf-8").read())   # newest of all: 0042 (idempotent rollback, exercised on every run)
        if _column_exists("agency_profile", "bank_name"):
            _run_sql(open(os.path.join(_PROPOSED_DIR, "0041_invoice_snapshot_bank_details.down.sql"), encoding="utf-8").read())   # newest first: 0041 (issue function without bank keys)
            try:    # then 0040, then 0038 (0039 is a data-only rename). 0040's down refuses (by design) once GST-inclusive invoices exist, e.g. rows left by an earlier test run: then it stays applied
                _run_sql(open(os.path.join(_PROPOSED_DIR, "0040_gst_inclusive_pricing.down.sql"), encoding="utf-8").read())
            except Exception:
                pass
            _run_sql(open(os.path.join(_PROPOSED_DIR, "0038_agency_bank_details.down.sql"), encoding="utf-8").read())
        if _column_exists("invoice_items", "piece_rate"):
            _run_sql(open(os.path.join(_PROPOSED_DIR, "0034_brand_controls_classification.down.sql"), encoding="utf-8").read()) if _column_exists("brands", "category_id") else None   # 0034 sits on top: its rollback runs first
            _run_sql(open(os.path.join(_PROPOSED_DIR, "0032_drop_distributor_price.down.sql"), encoding="utf-8").read()) if not _column_exists("product_prices", "distributor_case_price") else None   # 0032 / 0030 sit on top: their rollbacks run first
            _run_sql("alter table products drop constraint if exists ck_products_hsn_format")
            _run_sql(open(os.path.join(_PROPOSED_DIR, "0029_discounts_payments_policy.down.sql"), encoding="utf-8").read())   # 0029 sits on top of 0027: its rollback runs first
            _run_sql(open(os.path.join(_PROPOSED_DIR, "0027_invoice_case_piece_qty.down.sql"), encoding="utf-8").read())   # 0027 sits on top of everything: its rollback runs first
        if _table_exists("route_dispatches"):
            _run_sql("drop table route_dispatch_events, route_dispatch_notifications, route_dispatch_invoices, route_dispatch_routes, route_dispatches, dispatch_day_counters cascade")   # 0022 sits on top of everything (test data only: its rollback refuses to drop history)
        if _table_exists("route_stops"):
            _run_sql("delete from route_stops")   # test data only: the 0021 rollback refuses to drop a table that holds stops
            _run_sql(open(os.path.join(_PROPOSED_DIR, "0021_routes_management.down.sql"), encoding="utf-8").read())   # 0021 sits on top of everything: its rollback runs first
        _run_sql("drop function if exists purge_demo_customer(uuid, uuid)")   # 0023 sits on top of everything: its rollback runs first
        _run_sql("drop function if exists purge_inactive_product(uuid, uuid)")   # 0020 sits on top of everything: its rollback runs first
        if _column_exists("users", "avatar_file_id"):
            _run_sql("update order_items set unit_price = coalesce(unit_price, 0), line_total = coalesce(line_total, 0)")   # test data only: lets the 0019 rollback below run its normal path
            _run_sql(open(os.path.join(_PROPOSED_DIR, "0019_customer_features.down.sql"), encoding="utf-8").read())   # 0019 sits on top of everything: its rollback runs first
        _run_sql(open(os.path.join(_PROPOSED_DIR, "0018_invoice_share_live_agency.down.sql"), encoding="utf-8").read())   # 0018 sits on top of everything: its rollback runs first
    _run_sql(open(os.path.join(_PROPOSED_DIR, "0017_upi_payee_name.down.sql"), encoding="utf-8").read())   # 0017 first (it sits on top), exercising its rollback on every run
    if _table_exists("invoice_share_links"):
        down = open(os.path.join(_PROPOSED_DIR, "0015_invoices.down.sql"), encoding="utf-8").read()
        _run_sql("update invoices set status = 'CANCELLED' where status = 'DRAFT'; update invoices set invoice_number = 'T-' || replace(id::text, '-', '') where invoice_number is null")
        _run_sql(down[down.index("end $$;") + len("end $$;"):])   # without its data-protection guard: the test database holds only test data
    _run_sql("drop table if exists user_identities, password_reset_codes, password_reset_requests")   # 0009 (Google sign-in, removed) and 0035 live outside alembic's chain: remove what a previous run left behind
    _run_sql("drop function if exists app_salesman_has_route(uuid)")  # 0008 lives outside alembic's chain: remove what a previous run left behind
    # Imported (retailer-price-less) rows from the previous run block the 0010 downgrade by design; prices are never deleted in production, only here.
    _run_sql("do $$ begin if to_regclass('public.product_prices') is not null then alter table product_prices disable trigger trg_no_delete; "
             "delete from product_prices where full_case_price is null; alter table product_prices enable trigger trg_no_delete; end if; end $$")
    _run_sql("drop table if exists bill_request_events, bill_request_items, bill_requests, customer_request_events, customer_requests cascade; "
             "drop function if exists bill_request_fulfil(uuid, text, jsonb), customer_duplicate_check(text, text, text), bill_request_guard(), bill_request_item_guard(); "
             "drop sequence if exists seq_bill_request, seq_customer_request")   # 0014 (requests) lives outside alembic's chain too
    _run_sql("drop table if exists vehicle_closing_items, vehicle_closings, return_item_outcomes, order_fulfilment_items, order_fulfilments, stock_reservation_events, stock_reservations cascade; "
             "drop sequence if exists seq_closing; drop function if exists closing_review(uuid, boolean, text), closing_submit(uuid, jsonb, text, text), return_resolve(uuid, jsonb, uuid, text), "
             "sale_post(text, uuid, text, jsonb, text), order_fulfil(uuid, text, text, uuid, jsonb), order_cancel(uuid, text), order_confirm(uuid, uuid), order_invoice(uuid), "
             "invoice_issue(uuid, uuid), inventory_availability(uuid[]), inv_reserved(uuid, uuid)")   # 0013 (Phase 2) lives outside alembic's chain too
    _run_sql("drop function if exists inventory_sellable(uuid[]); drop function if exists inventory_decide_adjustment(uuid, boolean, text); "
             "drop function if exists inventory_decide_load(uuid, boolean, text); drop function if exists inventory_decide_inward(uuid, boolean, text); "
             "drop function if exists inv_post(uuid, uuid, text, bigint, text, uuid, numeric, uuid, text); drop sequence if exists seq_adjustment, seq_vehicle_load, seq_inward; "
             "drop table if exists stock_adjustments")   # 0012 lives outside alembic's chain too
    _run_sql("drop table if exists identity_keys, identity_config cascade; drop table if exists identity_nonce; drop function if exists identity_key_install(int, text), identity_key_revoke(int), identity_ctx(), identity_claim(text), identity_verify(text)")   # ID1/ID2 live outside alembic's chain
    command.downgrade(cfg, "base")  # exercises the downgrade path on every run
    command.upgrade(cfg, "head")
    if os.environ.get("INAIVO_TEST_LIVE_SCHEMA") != "1":  # =1 mimics production today (0006 + 0010 only): used to prove the code degrades, see docs
        _run_sql(open(_FEATURE_SQL, encoding="utf-8").read())
        _run_sql(open(os.path.join(_PROPOSED_DIR, "0011_agency_address_detail.up.sql"), encoding="utf-8").read())  # village/locality + district
        _run_sql(open(os.path.join(_PROPOSED_DIR, "0012_inventory.up.sql"), encoding="utf-8").read())  # centralised inventory (Phase 1)
        if MIRROR: _run_sql(open(_PROPOSED_SQL, encoding="utf-8").read())   # mirror: 0007 sits before 0013, as in production
        _run_sql(open(os.path.join(_PROPOSED_DIR, "0013_sales_orders.up.sql"), encoding="utf-8").read())  # sales, orders, reservations, returns, closing (Phase 2)
        _run_sql(open(os.path.join(_PROPOSED_DIR, "0014_requests.up.sql"), encoding="utf-8").read())  # customer / bill requests (salesman → office)
        _run_sql(open(os.path.join(_PROPOSED_DIR, "0015_invoices.up.sql"), encoding="utf-8").read())  # invoices: drafts, issue, PDF, share, payments
        _run_sql(open(os.path.join(_PROPOSED_DIR, "0017_upi_payee_name.up.sql"), encoding="utf-8").read())  # UPI payee name
        if not MIRROR: _run_sql(open(os.path.join(_PROPOSED_DIR, "0018_invoice_share_live_agency.up.sql"), encoding="utf-8").read())  # shared PDF prints the live Agency Profile
        _run_sql(open(os.path.join(_PROPOSED_DIR, "0019_customer_features.up.sql"), encoding="utf-8").read())  # profile photo link, price-pending order lines
        _run_sql(open(os.path.join(_PROPOSED_DIR, "0020_purge_inactive_product.up.sql"), encoding="utf-8").read())  # permanent removal of never-used inactive products
        _run_sql(open(os.path.join(_PROPOSED_DIR, "0021_routes_management.up.sql"), encoding="utf-8").read())  # routes management: codes, vehicle, stops
        _run_sql(open(os.path.join(_PROPOSED_DIR, "0022_route_dispatch.up.sql"), encoding="utf-8").read())  # consolidated route dispatch
        _run_sql(open(os.path.join(_PROPOSED_DIR, "0023_purge_demo_customer.up.sql"), encoding="utf-8").read())  # permanent removal of one demonstration customer
        if MIRROR: _run_sql("do $$ declare f record; begin for f in select oid::regprocedure as sig from pg_proc where pronamespace = 'public'::regnamespace and proname in ('purge_catalogue_product','purge_demo_account','purge_demo_invoice_audit') loop execute 'drop function ' || f.sig; end loop; end $$")   # idempotent re-runs
        if MIRROR: _run_sql(open(os.path.join(_PROPOSED_DIR, "0024_purge_catalogue_product.up.sql"), encoding="utf-8").read())   # mirror: production still has this purge function
        if MIRROR: _run_sql(open(os.path.join(_PROPOSED_DIR, "0025_purge_demo_account.up.sql"), encoding="utf-8").read())   # mirror: production still has this purge function
        if MIRROR: _run_sql(open(os.path.join(_PROPOSED_DIR, "0026_purge_demo_invoice_audit.up.sql"), encoding="utf-8").read())   # mirror: production still has this purge function
        _run_sql(open(os.path.join(_PROPOSED_DIR, "0027_invoice_case_piece_qty.up.sql"), encoding="utf-8").read())  # combined case + piece quantity: per-piece MRP / rate and the new amount formula
        _run_sql(open(os.path.join(_PROPOSED_DIR, "0029_discounts_payments_policy.up.sql"), encoding="utf-8").read())  # discounts, complementary authorisation, payment overflow
        _run_sql(open(os.path.join(_PROPOSED_DIR, "0030_manual_hsn_code.up.sql"), encoding="utf-8").read())  # manual HSN code (no foreign key to the rule table)
        _run_sql(open(os.path.join(_PROPOSED_DIR, "0032_drop_distributor_price.up.sql"), encoding="utf-8").read())  # distributor purchase price removed
        _run_sql(open(os.path.join(_PROPOSED_DIR, "0034_brand_controls_classification.up.sql"), encoding="utf-8").read())  # brand controls category and manufacturer
        _run_sql(open(os.path.join(_PROPOSED_DIR, "0035_password_reset_requests.up.sql"), encoding="utf-8").read())  # admin-managed password reset requests
        _run_sql(open(os.path.join(_PROPOSED_DIR, "0036_product_field_approval.up.sql"), encoding="utf-8").read())  # field-level product approval for office staff
        _run_sql(open(os.path.join(_PROPOSED_DIR, "0037_staff_guard_followup.up.sql"), encoding="utf-8").read())  # low-stock level stays with office staff; packaging is guarded in the database
        _run_sql(open(os.path.join(_PROPOSED_DIR, "0038_agency_bank_details.up.sql"), encoding="utf-8").read())  # bank name / account / IFSC on the agency profile
        _run_sql(open(os.path.join(_PROPOSED_DIR, "0039_rename_main_godown.up.sql"), encoding="utf-8").read())  # guarded rename of the seed godown (no-op where the row is absent)
        _run_sql(open(os.path.join(_PROPOSED_DIR, "0040_gst_inclusive_pricing.up.sql"), encoding="utf-8").read())  # prices include GST: tax is backed out of the price, never added
        _run_sql(open(os.path.join(_PROPOSED_DIR, "0041_invoice_snapshot_bank_details.up.sql"), encoding="utf-8").read())  # issued invoices freeze the bank details in their snapshot
        if not MIRROR: _run_sql(open(os.path.join(_PROPOSED_DIR, "0042_master_visibility_admin_availability.up.sql"), encoding="utf-8").read())  # non-staff keep names of inactive masters used by products; only an administrator changes availability
        _run_sql(open(os.path.join(_PROPOSED_DIR, "0043_payments_foundation.up.sql"), encoding="utf-8").read())  # pending collections, verification, reversal, one balance read model
        _run_sql(open(os.path.join(_PROPOSED_DIR, "0044_delivery_workflow.up.sql"), encoding="utf-8").read())  # per-stop deliveries, attempts, review, reminders
        _run_sql(open(os.path.join(_PROPOSED_DIR, "0045_settings_validation.up.sql"), encoding="utf-8").read())  # settings validation + notification preferences
        _run_sql(open(os.path.join(_PROPOSED_DIR, "0046_delivery_semantics.up.sql"), encoding="utf-8").read())  # closure kinds, order-fulfilment gate, order cancel, one time zone
        _run_sql(open(os.path.join(_PROPOSED_DIR, "0047_order_reminders_redelivery.up.sql"), encoding="utf-8").read())  # order reminders, linked re-delivery
        _run_sql(open(os.path.join(_PROPOSED_DIR, "0048_revoke_rls_auto_enable_execute.up.sql"), encoding="utf-8").read())  # rls_auto_enable() closed to PUBLIC, anon, authenticated, inaivo_app (no-op without Supabase)
        _run_sql(open(os.path.join(_PROPOSED_DIR, "0049_pin_rls_helper_search_path.up.sql"), encoding="utf-8").read())  # the five RLS helpers get a fixed search_path
        _run_sql(open(os.path.join(_PROPOSED_DIR, "0050_revoke_invoice_customer_outstanding_execute.up.sql"), encoding="utf-8").read())  # invoice_customer_outstanding no longer executable by inaivo_app
        _run_sql(open(os.path.join(_PROPOSED_DIR, "0051_revoke_app_setting_execute.up.sql"), encoding="utf-8").read())  # app_setting no longer executable by inaivo_app
        _run_sql(open(os.path.join(_PROPOSED_DIR, "0052_guard_reminder_runners.up.sql"), encoding="utf-8").read())  # reminder runners: staff or scheduler only, clock bounded
        _run_sql(open(os.path.join(_PROPOSED_DIR, "0053_restrict_purge_functions.up.sql"), encoding="utf-8").read())  # purge_* no longer executable by the runtime role (owner break-glass only)
        if not MIRROR: _run_sql(open(os.path.join(_PROPOSED_DIR, "0055_retire_purge_functions.up.sql"), encoding="utf-8").read())  # the five purge functions are dropped
        _run_sql(open(os.path.join(_PROPOSED_DIR, "0056_delivery_collection.up.sql"), encoding="utf-8").read())  # delivery + money collected in one transaction
        if not MIRROR: _run_sql(open(os.path.join(_PROPOSED_DIR, "0057_remove_invoice_tax_switch.up.sql"), encoding="utf-8").read())  # the invoice functions stop reading agency_profile.tax_enabled
        if not MIRROR: _run_sql(open(os.path.join(_PROPOSED_DIR, "0058_drop_agency_tax_enabled.up.sql"), encoding="utf-8").read())  # the column is dropped (guarded: refuses while a function still uses it)
        if not MIRROR: _run_sql(open(os.path.join(_PROPOSED_DIR, "0060_product_level_category.up.sql"), encoding="utf-8").read())  # a product keeps its own category (the brand's is only the default)
        if not MIRROR: _run_sql(open(os.path.join(_PROPOSED_DIR, "0062_low_stock_threshold_range.up.sql"), encoding="utf-8").read())  # the global low-stock threshold is 5-20 cases
        if not MIRROR: _run_sql(open(os.path.join(_PROPOSED_DIR, "0059_requests_workflow.up.sql"), encoding="utf-8").read())  # customer requests: more shop details, edit while pending, returned for correction
        if MIRROR:   # production DATA (verified 2026-12-16): tax switched off, no HSN tax rules (no tax is calculated anywhere)
            _run_sql("alter table agency_profile alter column tax_enabled set default false; update agency_profile set tax_enabled = false; delete from hsn_tax_codes")
        for _f in ([] if NO_P1 else _P1_UP):
            _pth = os.path.join(_PROPOSED_DIR, _f)
            if os.path.exists(_pth):
                _run_sql(open(_pth, encoding="utf-8").read())   # P1 (order preparation + overall bill discount): prepared, never executed in production
    if IDENTITY_MODE != "off":
        _run_sql(open(os.path.join(_PROPOSED_DIR, "ID1_signed_identity.up.sql"), encoding="utf-8").read())      # phase A
        with _owner.begin() as _c:
            _c.execute(text("select identity_key_install(1, :k)"), {"k": TEST_IDENTITY_KEY})
        if IDENTITY_MODE == "strict":
            _run_sql(open(os.path.join(_PROPOSED_DIR, "ID2_signed_identity_strict.up.sql"), encoding="utf-8").read())   # phase B
    if PROPOSED and not MIRROR:
        raw = _owner.raw_connection()
        try:
            raw.cursor().execute(open(_PROPOSED_SQL, encoding="utf-8").read())
            raw.commit()
        finally:
            raw.close()
    yield


@pytest.fixture(scope="session")
def client(migrated):
    with TestClient(app) as c:
        yield c


@pytest.fixture(autouse=True)
def _limiter_off():
    limiter.enabled = False
    limiter.reset()
    yield


def hdr(token: str) -> dict:
    return {"Authorization": f"Bearer {token}"}


def login(client, identifier: str, password: str = PW) -> dict:
    r = client.post("/api/v1/auth/login", json={"identifier": identifier, "password": password})
    assert r.status_code == 200, r.text
    return r.json()


def osql(sql: str, **params):
    """Run SQL as the table owner and commit (fixtures and assertions that must see committed state)."""
    with _owner.begin() as c:
        res = c.execute(text(sql), params)
        return res.fetchall() if res.returns_rows else None


_TEST_KEY = _identity.parse_key(TEST_IDENTITY_KEY, 1, 20)


def set_identity(c, user_id=None, role=None, auth=False, worker=False, *, claim=True, key=None, **issue_kw):
    """Give this connection's current transaction an identity the way the backend does: a signed app.ctx, or (compat-unsigned / off) the old settings."""
    if IDENTITY_MODE in ("off", "compat-unsigned"):
        c.exec_driver_sql("select set_config('app.user_id', %s, true), set_config('app.role', %s, true), set_config('app.auth', %s, true), set_config('app.worker', %s, true)",
                          (str(user_id or ""), role or "", "on" if auth else "", "on" if worker else ""))
        return
    ctx = _identity.issue(key or _TEST_KEY, user_id=user_id, role=role, auth=auth, worker=worker, **issue_kw)
    if claim:
        c.exec_driver_sql("select set_config('app.ctx', %s, true), identity_claim(%s)", (ctx, ctx))      # what the backend does: one statement
    else:
        c.exec_driver_sql("select set_config('app.ctx', %s, true)", (ctx,))
    return ctx


@contextmanager
def app_conn(user_id=None, role=None, auth=False, worker=False, commit=False):
    """A raw connection as the restricted runtime role with the given request context (what FastAPI sets per transaction)."""
    with app_engine().connect() as c:
        set_identity(c, user_id, role, auth, worker)
        try:
            yield c
            if commit:
                c.commit()
        finally:
            c.rollback()


@contextmanager
def owner_ctx_conn(user_id=None, role=None, commit=False):
    """Break-glass connection: the OWNER login (what MIGRATION_DATABASE_URL gives the CLI) with the context of a real administrator set for this transaction.
    Since 0053 the purge functions are executable by the owner only; the runtime role (app_conn) cannot call them."""
    with _owner.connect() as c:
        set_identity(c, user_id, role)
        try:
            yield c
            if commit:
                c.commit()
        finally:
            c.rollback()


def run(conn, sql: str, **p):
    res = conn.execute(text(sql), p)
    return res.fetchall() if res.returns_rows else None


def _phone() -> str:
    """A random 10-digit phone that no existing user has: the 1e9 space is small enough that thousands of fixture users collide now and then, so it is checked, not hoped."""
    while True:
        p = "9" + "".join(random.choice("0123456789") for _ in range(9))
        if not osql("select 1 from users where phone = :p", p=p):
            return p


class World:
    """A small realistic setup (users, route, approved product with packaging and price, locations). Test database only."""

    def __init__(self):
        s = uuid.uuid4().hex[:12]                                                     # 6 hex digits collided now and then across a long run (16M values, thousands of worlds)
        self.s = s
        mk = lambda role, name: osql("insert into users (full_name, phone, password_hash, role, email) values (:n, :p, :h, :r, :e) returning id",  # noqa: E731
                                     n=name, p=_phone(), h=PW_HASH, r=role, e=f"{name.lower().replace(' ', '.')}.{s}@example.com")[0][0]
        self.admin, self.office = mk("ADMIN", "Admin User"), mk("OFFICE_STAFF", "Office User")
        self.salesman, self.cust_user1, self.cust_user2 = mk("SALESMAN", "Sales User"), mk("CUSTOMER", "Customer One"), mk("CUSTOMER", "Customer Two")
        self.users = {k: osql("select phone from users where id = :i", i=getattr(self, k))[0][0] for k in ("admin", "office", "salesman", "cust_user1", "cust_user2")}

        def cust(uid, name):
            cid = osql("insert into customers (user_id, shop_name, owner_name, address, city, postal_code, phone) values (:u, :n, :n, 'Test Street', 'Test City', '600001', '9000000000') returning id",
                       u=uid, n=name)[0][0]
            osql("insert into wallet_accounts (customer_id) values (:c)", c=cid)
            return cid
        self.cust1, self.cust2 = cust(self.cust_user1, "Test Shop One"), cust(self.cust_user2, "Test Shop Two")
        route = osql("insert into routes (route_name, route_code) values (:n, :c) returning id", n=f"Test Route {s}", c=f"T{s}".upper()[:30])[0][0]
        osql("insert into salesman_route_assignments (salesman_id, route_id, effective_from) values (:s, :r, current_date - 30)", s=self.salesman, r=route)
        osql("insert into customer_route_assignments (customer_id, route_id, effective_from) values (:c, :r, current_date - 30)", c=self.cust1, r=route)
        cat = osql("insert into categories (name) values (:n) returning id", n=f"Test Category {s}")[0][0]
        self.product = self.new_product(cat=cat)
        osql("update stock_locations set active = false where location_type = 'GODOWN'")  # the agency has exactly one active godown
        self.godown = osql("insert into stock_locations (name, location_type) values (:n, 'GODOWN') returning id", n=f"Godown {s}")[0][0]
        veh = osql("insert into vehicles (registration_number, vehicle_name) values (:r, 'Test Vehicle') returning id", r=f"TN{s}")[0][0]
        self.vehicle = veh
        self.vloc = osql("insert into stock_locations (name, location_type, vehicle_id) values (:n, 'VEHICLE', :v) returning id", n=f"Vehicle {s}", v=veh)[0][0]
        osql("insert into vehicle_assignments (vehicle_id, salesman_id, assigned_from) values (:v, :s, now() - interval '1 day')", v=veh, s=self.salesman)

    def new_product(self, cat=None, price="300.00", approved=True, per_case=9, half=5, quarter=3) -> uuid.UUID:
        cat = cat or osql("select id from categories limit 1")[0][0]
        code = "P" + uuid.uuid4().hex[:8]
        status = "APPROVED" if approved else "PENDING"
        pid = osql("insert into products (product_code, name, category_id, tax_rate, status, created_by, approved_by, approved_at) "
                   "values (:c, 'Sample product', :cat, 5, :st, :a, case when :ap then :a end, case when :ap then now() end) returning id",
                   c=code, cat=cat, st=status, a=self.admin, ap=approved)[0][0]
        opts = (("CASE", "Case", per_case), ("PIECE", "Piece", 1)) if per_case == 1 else (("CASE", "Case", per_case), ("HALF_CASE", "Half case", half), ("QUARTER_CASE", "Quarter case", quarter), ("PIECE", "Piece", 1))   # a 1-piece case has no half or quarter
        for unit, name, qty in opts:
            osql("insert into product_packaging_options (product_id, unit_code, display_name, piece_quantity) values (:p, :u, :n, :q)", p=pid, u=unit, n=name, q=qty)
        osql("insert into product_prices (product_id, full_case_price, piece_price, effective_from, approval_status, approved_by, approved_at, created_by) "
             "values (:p, cast(:pr as numeric), round(cast(:pr as numeric) / cast(:pc as integer), 4), now() - interval '1 day', :s, case when :ap then :a end, case when :ap then now() end, :a)",
             p=pid, pr=price, pc=per_case, s="APPROVED" if approved else "PENDING", ap=approved, a=self.admin)
        return pid

    def admin_ctx(self):
        return dict(user_id=self.admin, role="ADMIN")

    def stock(self, product, pieces, location=None):
        """Approved stock through the real approval function (admin context)."""
        loc = location or self.godown
        inward = osql("insert into stock_inwards (inward_number, destination_location_id, submitted_by) values (:n, :l, :u) returning id",
                      n="GRN-" + uuid.uuid4().hex[:8], l=loc, u=self.office)[0][0]
        osql("insert into stock_inward_items (stock_inward_id, product_id, quantity_pieces) values (:i, :p, :q)", i=inward, p=product, q=pieces)
        with app_conn(**self.admin_ctx(), commit=True) as c:
            run(c, "select approve_stock_inward(:i, :u, true)", i=inward, u=self.admin)
        return inward


@pytest.fixture
def world() -> World:
    return World()



# Orders approved before E1 (no locked_at) keep the older "prepare after approval" workflow. These modules cover that workflow, so they approve the pre-E1 way; the lock itself is
# covered by test_zz_order_edit_and_lock.py and test_zz_order_approval_discount.py.
_LEGACY_APPROVAL = {"test_zz_d_approval_and_invoice", "test_zz_d_audit_cancelled_order_draft", "test_zz_d_cancel_drafts", "test_zz_g_drafts_payment_stock", "test_zz_h_d2_pending_flag_security",
                    "test_zz_p1_guc_bypass", "test_zz_p1_order_preparation_api", "test_zz_p1_order_preparation_db", "test_zz_w1_default_discount_and_filters", "test_zz_w1_discount_approval"}


@pytest.fixture(autouse=True)
def _pre_e1_approval(request, monkeypatch):
    if request.module.__name__.rsplit(".", 1)[-1] in _LEGACY_APPROVAL:
        monkeypatch.setattr("app.services.order_prep.e1_installed", lambda db: False)
        locking = _function_exists("orders_autolock")
        if locking:
            _run_sql("alter table orders disable trigger trg_orders_autolock")
        yield
        if locking:
            _run_sql("alter table orders enable trigger trg_orders_autolock")
        return
    yield


@pytest.fixture()
def route_limits():
    """The route-limited rule E3 replaces, restored for one test: tests of that rule now prove E3's rollback still works."""
    def run(name):
        _run_sql(open(os.path.join(_PROPOSED_DIR, name), encoding="utf-8").read())
    run("E3_salesman_all_routes.down.sql")
    yield
    run("E3_salesman_all_routes.up.sql")
