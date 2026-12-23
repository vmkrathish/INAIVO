# Proposed migrations (not applied, not part of `alembic upgrade head`)

`0007_function_search_path` is prepared, tested locally and **waiting for the owner's approval** before it is applied to Supabase.
It lives here, outside `alembic/versions/`, so that `alembic current` and `alembic upgrade head` on the live project stay at `0006`.

To apply it after approval: copy `0007_function_search_path.{up,down}.sql` to `alembic/sql/`, add `alembic/versions/0007_function_search_path.py`
(same shape as `0006_admin_features.py`, `down_revision = "0006"`), then `alembic upgrade head`.

Local test run with it applied: `INAIVO_TEST_PROPOSED=1 pytest`.


## 0008_route_scope_and_shop_location (proposed; waiting for the owner's approval)

Adds `salesman_route_assignments.assignment_mode` (`ALL` / `SPECIFIC`, `route_id` nullable only for `ALL`), the `app_salesman_has_route()` helper,
an `ALL`-aware `app_salesman_has_customer()` (same signature, same RLS policies), and optional `customers.latitude / longitude` (`numeric(9,6)`).
It is independent of 0007 (apply either, in either order). When applying, copy the `.up/.down.sql` files to `alembic/sql/`, add `alembic/versions/0008_...py`
(same shape as `0006_admin_features.py`; `down_revision` is the current head, `"0006"` or `"0007"`), then `alembic upgrade head`.
**Apply the migration before deploying the application code that uses it.** The test suite always applies it (see `tests/conftest.py`).


## 0010_distributor_price (applied 2026-11-14; now a normal Alembic revision, `down_revision = "0006"`)

Adds `product_prices.distributor_case_price`, makes the retailer price nullable ("Pending retailer price"), guards approval and the case-MRP ceiling, adds `set_retailer_price()`.
It lives in `alembic/sql/` and `alembic/versions/0010_distributor_price.py`. Any of 0007/0008/0009, when approved, chains after it (`down_revision = "0010"`).
Rollback refuses while a price row has no retailer price: first `scripts/rollback_catalogue_import.sql`. Dropping the column discards stored distributor prices.
Catalogue import: `python -m app.cli import-catalogue --admin-phone P [--dry-run]`; checks: `scripts/verify_catalogue_import.sql`, `scripts/catalogue_import_fingerprint.sql`.


## 0030_manual_hsn_code, 0031_backfill_product_manufacturer, 0032_drop_distributor_price (applied 2026-11-22)

0030 drops `products_hsn_code_fkey` (the HSN is typed by hand; `hsn_tax_codes` stays as the optional tax-rule lookup) and adds `ck_products_hsn_format` (4, 6 or 8 digits, or empty).
0031 is data only: a product with a brand but no manufacturer takes its brand's manufacturer; nothing already set is overwritten.
0032 removes the Distributor Purchase Price completely: `product_prices.distributor_case_price` and `ck_product_prices_distributor_nonneg`. Its rollback re-adds an EMPTY column.

## 0033_drop_distributor_price_from_backup, 0034_brand_controls_classification (applied 2026-11-22)

0033 drops `distributor_case_price` from the demo backup copy `demo_catalogue_backup_20261114.product_prices` (the backup schema exists only in production, so the test database does not run it). Every other column and all rows are kept; its rollback re-adds an EMPTY column.

0034 makes the Brand the single source of truth for Category and Manufacturer: adds `brands.category_id` (+ index), seeds it from each brand's products (most used category; ties to the name that sorts first), repairs existing products to match their brand (only `category_id` / `manufacturer_id`), and adds two triggers: `trg_brand_classification` (a product always takes both values from its brand) and `trg_brand_propagate` (editing a brand's mapping updates its products in the same transaction). Applied to production BEFORE the backend that reads the column was deployed (the old backend keeps working with it). In production it changed exactly 3 products (Bisleri / Kinley Club Soda, Tilo Paneer Soda): their previous category is saved outside the repository.


## 0035_password_reset_requests (admin-managed password resets)

Adds `password_reset_requests` and `password_reset_codes` (both with row-level security; no password or token is ever stored, codes are kept only as a keyed hash). Additive: nothing existing is altered. Rollback drops only these two tables.
`0009_user_identities` (Google sign-in links) is no longer used by the application; the table is empty and is left in place until a separate approval to drop it.

## 0036_product_field_approval (field-level product approval)
Applied to production 2026-11-25. Policies and one trigger only; no data is changed or deleted.
- `trg_aa_staff_columns` (BEFORE UPDATE on `products`): office staff may change only name, HSN code and image of an approved product; any other column is refused with 42501.
- `product_change_requests`: `staff_all` replaced by `staff_read`, `staff_insert` (own requests only) and `admin_update`; `trg_admin_decision` now also protects reviewed_by / reviewed_at / review_note.
- Down script restores the previous policies and trigger arguments.

## 0037_staff_guard_followup (audit follow-up to 0036)
Applied to production 2026-11-25. Functions and one trigger only; no data is changed.
- `low_stock_pieces` is an inventory control (inventory:write, which office staff already hold), so the 0036 column guard no longer refuses it.
- `trg_aa_staff_packaging` on `product_packaging_options`: office staff cannot insert, update or delete packaging of an APPROVED product directly (42501); a PENDING / REJECTED product stays editable by its author. Administrators and the approval functions are unaffected.

## 0038_agency_bank_details (NOT applied to production)
Adds nullable `bank_name`, `bank_account_number`, `bank_ifsc` to `agency_profile` with format checks (account 6–24 digits, IFSC `^[A-Z]{4}0[A-Z0-9]{6}$`). Writes no values: bank details are entered in Admin only after the IFSC and account number are verified. Down drops the checks and columns.

## 0039_rename_main_godown (NOT applied to production)
Renames the godown `e603fd3f-8eaf-4013-ac5e-f58bb784e632` from `[DEMO] Main godown` to `Main Godown` by id, guarded by the old name and by no existing `Main Godown`. Same row, so UUID, balances and relationships are unchanged. Idempotent; down reverses. The demo seed accepts either name.

## 0040_gst_inclusive_pricing (NOT applied to production)
Prices include GST: `invoice_versions_check` becomes `grand_total = subtotal - discount_total - wallet_adjustment + round_off` with `cgst+sgst+igst <= subtotal - discount_total`, and `invoice_write_lines` extracts GST from the price instead of adding it. Existing rows are unchanged. Down fails by design if inclusive-tax rows exist. Apply 0038 → 0039 → 0040 in order, with approval.

## GST_CONFIGURATION_PROPOSED.sql (manual, NOT applied)
Candidate `hsn_tax_codes` rows, each to be verified by HSN before running. No Admin screen exists for this table.

## 0041_invoice_snapshot_bank_details (NOT applied to production)
Replaces only `invoice_issue_draft` so that issuing an invoice also freezes `bank_name`, `bank_account_number` and `bank_ifsc` inside the invoice-version snapshot. Requires 0038. No table, column, grant or existing row changes; invoices already issued keep their snapshot unchanged (they have no bank keys and print no bank box). Down restores the previous function body; snapshots already written stay as they are.

## 0042_master_visibility_admin_availability (NOT applied to production)
Policies and one trigger on `brands`, `categories`, `manufacturers`; no table, column, row or grant changes. (1) `catalogue_read` now also lets a non-staff session read an INACTIVE row while a visible (approved) product still uses it, so a salesman or customer keeps seeing the brand / category / manufacturer names of existing products after a deactivation; unused inactive rows stay hidden and nothing is offered for new assignments. (2) `trg_master_availability` (`master_availability_guard()`): an OFFICE_STAFF session cannot insert an inactive row or change `active` (42501); ADMIN and owner sessions are unaffected. Rollback: `0042_..._admin_availability.down.sql` (restores the 0003 policies, drops the trigger and function). Verified locally only.

## 0043_payments_foundation (Phase 1; NOT applied to production)
Pending salesman collections, office verification, audited reversal, payment idempotency and one balance read model. Additive and idempotent; no existing payment, allocation or invoice row is changed. **Adds:** nullable columns on `payments` (`idempotency_key`, `submitted_at`, `verified_by/at`, `rejected_by/at`, `review_note`, `flag_reason`, `flagged_at`, `reversed_by/at`); status `REJECTED`; tables `payment_events` (append-only history) and `payment_reversals` (one open and one executed per payment); views `v_invoice_payment_summary` and `v_confirmed_payments` (security_invoker); triggers `trg_payments_guard` (money facts immutable; status moves only through the workflow) and `trg_payment_allocation_guard` (allocations only for a CONFIRMED payment, never edited); functions `payment_record / submit / update_reference / verify / reject / flag / reversal_request / reverse / reversal_decline` (the old `invoice_record_payment` stays as a wrapper); `invoice_customer_outstanding` now reads the view; `invoice_cancel` and `invoice_share_document` are patched in place from their live definitions; payments RLS (`own`: a customer sees only their CONFIRMED rows; `salesman_insert`: PENDING only).
**Rules:** a PENDING payment never creates an allocation and never reduces what is owed; REVERSED keeps the payment and its allocations and every balance excludes it; a UPI payment needs a 6-40 character reference before it is confirmed; verification and rejection by the collector are refused; only an ADMIN executes a reversal (office staff request it).
**Before applying:** the script itself aborts (changing nothing) if a payment is allocated for more than its amount or an allocation sits on a non-CONFIRMED payment. Inspect duplicates of `payment_reference` first (already unique) - the new unique indexes are on columns that are empty today.
**Rollback** (`0043_payments_foundation.down.sql`): restores the old functions, policies and status check and drops everything above. Since Phase 9.4 it REFUSES, with no override, while ANY payment history exists: a row in `payment_events` or `payment_reversals`, a payment that is `REVERSED`, `REJECTED` or `CANCELLED`, or a payment carrying idempotency, submission, verification, rejection, flag or reversal data (the rollback would destroy that irreversibly, and the old balance logic would misread reversed payments). The script runs inside one `begin; … commit;`, so a refusal stops every later statement even in a client without `ON_ERROR_STOP`. It never archives or deletes records for you: after real payment use, restore from a verified backup instead. Payments recorded before 0043 do not block it. (The earlier override `app.payment_rollback_ok` is gone: a session-level setting could leak across pooled connections and silently disable the guard.)


## 0044 delivery_workflow (Deliveries)
Per-stop deliveries (one per invoice on a dispatch), append-only attempts/items/events, office review after the attempt limit (setting `delivery.max_attempts`, default 3), reminders (`delivery_reminders_run`), and a
guarded stock path for MANUAL invoices only (`delivery.stock_posting`, default OFF; order-linked invoices never post stock; ledger type `SALE_INVOICE_OUT`, unique per attempt line).
Rollback: `0044_delivery_workflow.down.sql` refuses, with no override, while any delivery workflow data exists (attempts, attempt lines, events, deliveries linked to invoices or dispatches, delivery lines linked to invoice lines); it also drops the `app_setting(text, jsonb)` helper that the 0044 up created, so a full rollback leaves the 0041 function set. `0046_delivery_semantics.down.sql` refuses while any delivery carries a closure kind or closed-undelivered pieces, and `0047_order_reminders_redelivery.down.sql` refuses while any order reminder or re-delivery link exists (same rules: no override, one transaction, nothing archived). Not applied to production.
`0044_delivery_reminders_schedule.sql` (pg_cron) is a separate, optional, hand-run file; see its header for the Free-plan pause limitation.

## 0045_settings_validation
Database validation of the known `app_settings` keys (type and range, rejected with 22023) and notification preferences honoured by the delivery notifier (`notifications.delivery_failed|delivery_review|delivery_reminder`, default on). No data is rewritten. Down removes the trigger and restores the 0044 notifier; stored values stay. Not applied to production.

## 0048_revoke_rls_auto_enable_execute (NOT applied to production)
Closes the one Supabase-flagged exposure: `public.rls_auto_enable()` (event-trigger function behind `ensure_rls`) is executable by PUBLIC/anon/authenticated. Revokes EXECUTE from PUBLIC, anon, authenticated and inaivo_app; touches nothing else. EXECUTE is checked when an event trigger is *created*, not when it fires, so `ensure_rls` keeps working (proved by `scripts/verify_event_trigger_rls.sql`, run as a superuser on a disposable database). Idempotent and a no-op where the function is absent. Down grants EXECUTE to PUBLIC again (restores the previous state).

## 0049_pin_rls_helper_search_path (NOT applied to production; needs a decision)
Pins `search_path = public, pg_temp` on app_role, app_is_admin, app_is_staff, app_user_id, app_flag (the five `function_search_path_mutable` warnings). Bodies unchanged; down resets the setting. Trade-off: a function with a SET clause cannot be inlined, so an RLS policy that calls a helper per row costs about 3 microseconds more per row (1,000,000 rows: 93 ms -> ~3.0 s on a disposable DB). Production tables are small today. Alternative: keep helpers unpinned and schema-qualify their bodies (about 86 ms), which leaves the linter warning. Decide before applying.

## 0050_revoke_invoice_customer_outstanding_execute (NOT applied to production; needs approval)
Removes EXECUTE on `invoice_customer_outstanding(uuid, uuid)` from PUBLIC, anon, authenticated and inaivo_app. The function is SECURITY DEFINER with no actor check: a customer session running SQL as inaivo_app could read another customer's outstanding balance (measured locally). No API route calls it; only DEFINER functions (invoice_write_lines, payment_record, payment_verify) do, and they run as the owner. Idempotent; down re-grants to inaivo_app (re-opens the cross-customer read).

## 0051_revoke_app_setting_execute (NOT applied to production; needs approval)
Same pattern for `app_setting(text, jsonb)`: the settings table is staff-only under RLS, but the DEFINER reader let any session read any key. The application reads settings straight from the table; only DEFINER functions (delivery_setting_int, reminder runners, delivery_record, notification helpers) call it. Idempotent; down re-grants.

## 0052_guard_reminder_runners (NOT applied to production; needs approval)
`delivery_reminders_run(timestamptz)` and `order_reminders_run(timestamptz)` are global SECURITY DEFINER runners with no actor check and a caller-chosen clock. 0052 renames each original to `<name>_core` (body, owner and advisory-lock key unchanged; EXECUTE removed from inaivo_app) and installs a thin wrapper under the old name. Through a runtime login (session_user <> owner) the wrapper requires `app_is_staff()` or the scheduler's `app_flag('worker')`, and a clock within 60 s of now(). The owner (migrations, tests, pg_cron under the owner login) is unrestricted. The application only ever passes now(), so office, admin and scheduler behaviour is unchanged. No reminder or notification row is touched. Idempotent and self-healing: re-run it after re-applying 0044 / 0046 / 0047 (their CREATE OR REPLACE puts the unguarded body back). Down restores the original names and grants and reopens the hole (documented in the file). Requires 0044 and 0047 first; on a database without the runners it does nothing, and a LATER 0044 / 0047 would create them executable, so apply 0052 after them.

## 0053_restrict_purge_functions (NOT applied to production; needs approval)
The five permanent-removal functions (`purge_inactive_product`, `purge_demo_customer`, `purge_catalogue_product`, `purge_demo_account`, `purge_demo_invoice_audit`) are SECURITY DEFINER, run as the table owner, switch the append-only / no-delete triggers off while they work, and are executable by `inaivo_app` (and `service_role`, through Supabase's default privileges). Their only identity check, `require_admin(p_user)`, compares two **session settings** (`app.role`, `app.user_id`): any session running SQL as `inaivo_app` can set both with `set_config()` and does not need a real administrator (the user id is never looked up). 0053 revokes EXECUTE on every `public.purge_*` function from PUBLIC, anon, authenticated, service_role and inaivo_app; the owner keeps it. No function body, table, row or trigger changes, and `require_admin()` stays as a second factor. `service_role` is used only as the Storage HTTP key (never as a database role) by the application, the CLI and the tests, so no workflow depends on it. Idempotent; re-run it after any re-run of 0020 / 0023 / 0024 / 0025 / 0026 (each grants EXECUTE to `inaivo_app` again). The down script restores the pre-0053 privileges (inaivo_app and service_role) and therefore REOPENS the forged-context exposure.
**Superseded by 0055.** The owner has decided to retire all five functions, so no break-glass procedure is provided and the `python -m app.cli purge-*` commands were removed from the application. 0053 stays in the chain because it closes the exposure if it is applied on its own, and because replaying 0020 / 0023-0026 re-creates the functions with EXECUTE for `inaivo_app`.

## 0055_retire_purge_functions (NOT applied to production; needs approval)
Drops the five `public.purge_*` functions (looked up by name in `pg_proc`, no CASCADE, so a dependent object stops the migration instead of being dropped). Nothing else is touched and no row is deleted. Production check (SELECT only, 2026-12-06): all five exist, SECURITY DEFINER, owner `postgres`, EXECUTE for `postgres`, `service_role` and `inaivo_app`; no trigger, function or view depends on them; the data they were written to remove (demo login, demo invoice audit rows, `[DEMO]` customers, non-approved products) is already gone. Idempotent. Applying 0055 alone is enough to close the exposure in production; applying 0053 first changes nothing that matters and does no harm.
**Rollback is a no-op by design** and prints a notice: it never recreates a function or a grant. To bring one back, replay the specific 0020 / 0023-0026 up script on purpose and run 0053 immediately afterwards. Rows a purge already removed cannot be restored by any rollback; only a backup can.
Application changes made with it: the `purge-product`, `purge-catalogue-products`, `purge-demo-invoice-audit`, `purge-demo-account` and `purge-demo-customers` CLI commands, `app/data_corrections.py` and `purge_product()` in `app/catalogue_update.py` were removed. Release order: this migration must be applied **after** (or together with) the backend that no longer calls the functions; the deployed backend `36ec00b` does not call them either (it has no purge code path in the API; only the CLI, which is run by hand).

## 0057_remove_invoice_tax_switch and 0058_drop_agency_tax_enabled (NOT applied to production; need approval)
The "Apply tax on invoices" switch is removed from the product. Production has `agency_profile.tax_enabled = false` (one row), no stored invoice carries tax (all `cgst/sgst/igst` are 0.00), and the only issued invoice's frozen snapshot says `tax_enabled: false`.
**0057** rewrites `invoice_blockers`, `invoice_issue`, `invoice_issue_draft` and `invoice_write_lines` (CREATE OR REPLACE: owner, SECURITY DEFINER, search_path and EXECUTE grants are kept) without the tax branches: only a missing invoice prefix can block an issue, no GST is worked out, and new snapshots no longer carry a `tax_enabled` key. Stored snapshots, invoice lines, HSN codes, `hsn_tax_codes` and every amount are untouched. A database that still carries the 0018 live-agency `invoice_share_document` gets its one `'tax_enabled', ap.tax_enabled` pair removed; production's version never had it, so there it does nothing. Safe before or after the application code.
**0058** drops the column. It refuses to run while any `public` function still mentions `tax_enabled`, so it cannot run before 0057. **Release order:** deploy the application code (it no longer reads or writes the column; an older app that still sends `taxEnabled` is accepted and ignored), then 0057, then 0058. Rollback: 0058 down re-adds the column (default true, existing row set to false), 0057 down restores the four functions exactly as production ran them on 2026-12-10 (verified identical on a production-equivalent database).
Tests that re-applied older migrations over the invoice functions (`0041` down/up) now cut the bank keys out of the current function instead, because those old scripts still read the dropped column.

## Hardening notes for 0043 / 0044
Every function these migrations create, replace or patch in place (including `invoice_cancel`, `invoice_share_document`, `stop_reminders_on_delivery`) is now in its migration's REVOKE block, so none is executable by PUBLIC/anon/authenticated; `tests/test_security_hardening.py` fails if a created function is missing from its revoke list.


## 0060_product_level_category (proposed; waiting for the owner's approval)

Lets a product keep its own category. Replaces the bodies of two trigger functions only (same triggers, same names): `apply_brand_classification()` no longer overwrites
`products.category_id` from the brand (the brand's category becomes the default used only when a product is inserted without one; the manufacturer still follows the brand), and
`propagate_brand_classification()` no longer rewrites every product of a brand when the brand's category changes (the manufacturer is still carried). It changes no rows: every product
keeps the category it has today. Correcting a product (for example Bisleri Club Soda 300ml -> Soda and Club Soda) is a separate edit through the app after it is applied.
The `.down.sql` restores the previous bodies exactly. **Apply the migration before deploying the application code that sends a category.** The test suite always applies it (see `tests/conftest.py`).
**Deployment dependency (verified against the code and the tests):** `app/services/products.py` (`_check_category`, `_brand_classification(need_category=...)`) sends a product's own category. Without 0060 the old 0034 trigger silently overwrites it with the brand's category: nothing crashes, but the chosen category is lost. The mirror run (production-equivalent schema) shows exactly this as 4 failures in `tests/test_product_hsn_manufacturer.py`; they are kept as known, not suppressed. Keep 0060 proposed; do not apply it to production without the owner's approval and apply it BEFORE deploying this code.


## 0062_low_stock_threshold_range (proposed; waiting for the owner's approval)

Database-side guard for the 5-20 case range of the global low-stock threshold (`inventory.low_stock_cases`): replaces only the body of `app_settings_validate()`; changes no stored value. The application already enforces the range, so this is defence in depth and can be applied later. `.down.sql` restores the 0045 body.


## 0059_requests_workflow (proposed; waiting for the owner's approval) — Customer Requests only

Recovered from PR #4 (`d8a86d0`), **without** its Bill Requests part (Bill Requests were retired by BR1; no `bill_requests` change is made). Additive: `customer_requests` gains `alt_phone`, `state`, `district`, `updated_at`, `updated_by`
and the status `RETURNED`; `customer_request_events` gains `RETURNED`, `EDITED`, `RESUBMITTED`; two row-level-security policies let the salesman who raised a request correct it while it is PENDING or RETURNED (only back to PENDING, never touching the review fields).
`.down.sql` refuses while any RETURNED request or edit/return event exists.
**The application works WITHOUT it**: requests are created and decided exactly as before; `GET /capabilities` reports `customerRequestDetails: false`, the web and Flutter screens hide the extra fields and "Return for correction" and never send them, and the API answers `409 NEEDS_MIGRATION` if a client asks for them anyway.
Apply it whenever convenient (no ordering constraint with the code); the features then switch on by themselves. The test suite applies it except in `INAIVO_TEST_MIRROR=1` (the production-equivalent schema), where a test proves the graceful behaviour.
Not changed: who may approve (the office and the administrator, as in the release). The PR made approval administrator-only; that is a business decision left to the owner.
