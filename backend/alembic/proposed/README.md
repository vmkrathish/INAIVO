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
