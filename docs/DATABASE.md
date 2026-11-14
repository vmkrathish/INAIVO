# Database architecture (v1.6)

PostgreSQL (Supabase, Postgres 17; developed and tested on 16). Single agency: there is no tenant column anywhere (a test enforces it). The database is authoritative: its rules hold even if an application bug or a direct SQL session tries to break them. Migrations are plain SQL files in `backend/alembic/sql/`, wrapped by four Alembic revisions.

| Revision | Contents |
|---|---|
| 0001 core schema | 12 enums, 62 tables, indexes, the circular invoice↔version link resolved with a composite deferred foreign key |
| 0002 functions and triggers | request-context helpers, invariants, approval workflows, audit, reconciliation views, document numbers |
| 0003 security | runtime role `inaivo_app`, privileges, row-level security on all 63 tables, guards |
| 0004 storage buckets | six private buckets (skipped with a notice on databases without a `storage` schema) |
| 0005 function privileges | revokes the default PUBLIC execute on every INAIVO function (found by the live security check: six trigger guards created after the revoke step in 0003 still carried it) |

## Tables (63 = the 60 requested + 3 supporting)
Added: `device_tokens` and `notification_deliveries` (reliable push), `status_transitions` (workflow rules as data). Columns added beyond the brief: `users.failed_login_count/locked_until/created_by/updated_by`, `wallet_accounts.balance` (cached projection), `file_assets.upload_status/uploaded_at`, `vehicle_loads.direction` (LOAD or UNLOAD), `invoice_versions.round_off`, `outbox_events.dedupe_key/last_error`, `idempotency_keys.user_id`, `notifications.dedupe_key`, `refresh_tokens` unchanged. Domains: agency/users/sessions · customers/routes/assignments (history, no overlaps) · catalogue/packaging/pricing/approvals · suppliers/purchasing/locations/stock · vehicles · orders/prebooking · invoices (immutable versions) · delivery/reminders · payments/collections/settlements · returns/wallet · shop stock · notifications/announcements/complaints · audit/idempotency/outbox/settings/HSN/free supply.

## Rules the database enforces (each has a test in `backend/tests/test_invariants.py`)
- One agency row (`id = 1`, never deleted). Four roles only. Salesman columns must reference a SALESMAN, customers a CUSTOMER.
- Quantities are whole pieces (`bigint`); a product's full case is authoritative; half and quarter cases must be smaller whole-piece counts (9/5/3/1 accepted); an order line's pieces must equal ordered quantity × the option's pieces.
- Money is `numeric`. Prices have effective dates; two approved prices for one product can never overlap; approving a new price closes the old one at the new start, so the old price stays live until then. Pending products and prices are invisible to customer catalogues and cannot be ordered.
- Stock: the append-only `stock_movements` ledger is the truth; `stock_balances` is a projection updated in the same statement under a row lock, so concurrent withdrawals cannot oversell (tested with 6 threads) and stock cannot go negative. Unapproved products cannot hold stock. Approving an inward posts to the ledger exactly once (status check plus unique index); pending or rejected inwards post nothing. Views `v_stock_reconciliation`, `v_wallet_reconciliation`, `v_reconciliation_discrepancies` compare projections with ledgers.
- Wallet: append-only ledger with a unique idempotency key, a cached balance that can never go negative, one credit per return, payouts cannot exceed the balance.
- Invoices: a version becomes immutable once ACCEPTED (only `payment_status` may change); lines are never edited or deleted; revisions are new versions; only the invoice's own customer can acknowledge, once.
- Status transitions are validated from `status_transitions`; terminal states cannot change. Prebookings never touch stock. Reminders stop only when a delivery is DELIVERED or CANCELLED; acknowledging one does not complete the delivery.
- Approvals: only an ADMIN can approve products, prices, stock inwards, returns (`approve_*` functions run as the owner and re-check role and identity); staff cannot forge approved ledger rows, cannot approve their own work, and cannot edit decided inwards or loads. Staff cannot approve a vehicle load they created.
- Financial and stock history is never deleted (triggers plus revoked privileges). Sensitive tables write an audit row (before/after, never password hashes).

## Decisions for the owner
1. Approvals are **ADMIN-only**; delegating approval to specific office staff is not modelled.
2. Vehicle loading requires **exactly one active godown**.
3. Orders **do not reserve stock** (the brief says prebooking must not, and gave orders no reservation rule); stock is deducted at dispatch and the database refuses a dispatch that would go negative.
4. `piece_price` is stored to 4 places for display; invoice lines are computed once per line as `case price × pieces ÷ pieces per case`, rounded half up to 2 places (never from the rounded piece price). The Python and TypeScript implementations share test vectors.
5. Document numbers (`ORD-000001`) come from sequences: unique and increasing, **not gap-free**. If statutory invoice numbering must be gap-free, that needs a locked counter table instead.
6. Whether invoice totals are rounded to the rupee (`round_off`), and whether the case price includes tax, remain undecided.

## Row-level security model
The API connects as **`inaivo_app`**, which is not a superuser and has no `BYPASSRLS`. For each transaction FastAPI sets `app.user_id` and `app.role` from the verified database identity (never from client input). Policies then limit each role: customers see and create only their own records; salesmen see assigned customers, their own orders, vehicle and stock location; staff see operations but not the audit log or settings writes; the administrator sees everything. `anon` and `authenticated` (Supabase's public API roles) have no privileges on any table, so the Data API exposes nothing. **RLS does not protect against the service-role key or the table owner (they bypass it)**: that key is used only for Storage signed URLs, only by the backend, and the owner connection is used only for migrations and the admin bootstrap. FastAPI still authorises every request.

## Connecting
Runtime: the **transaction-mode pooler** (port 6543, user `inaivo_app.<ref>`); the driver disables server-side prepared statements (`prepare_threshold=None`) and sets `statement_timeout` per transaction, which both work behind a transaction pooler. Migrations: the **session pooler** (port 5432, user `postgres.<ref>`, IPv4 compatible) or a direct connection (IPv6). Not verified against the live project.

## Applying, rollback and recovery
1. Back up (Supabase dashboard backups; point-in-time recovery needs a paid plan: verify on your plan). 2. `alembic upgrade head`. 3. Run `backend/scripts/verify_schema.sql` (all PASS) and `verify_rollback.sql` (expects an error starting `VERIFY_OK`, no `(BAD)`). Roll back with `alembic downgrade -1` (or `base`); the downgrade drops only INAIVO's own objects. Never drop or alter Supabase's `auth`, `storage` or `extensions` objects.

## The INAIVO Supabase project (applied 13 Nov 2026)
Organization `INAIVO` (`cmqrsvzkqelosjwjlmfx`) · project `vmkrathish-max's Project` · reference `kkelgkxcabujmqmqhxta` (confirmed by the owner; re-checked immediately before the first write) · region `ap-northeast-2` (Seoul, unchanged) · Postgres 17.11.

**Before:** `public` empty; Supabase system objects only (`auth`, `storage`, extensions `pg_stat_statements, pgcrypto, plpgsql, supabase_vault, uuid-ossp`, `rls_auto_enable` and 7 event triggers). **Applied:** migrations 0001 to 0005 as Supabase migrations named `inaivo_000N_...`, `alembic_version` stamped `0005`. **Preserved:** every Supabase system object (event triggers still 7, extensions unchanged apart from `btree_gist` added in the `extensions` schema). The GMS project was not touched.

**Verified live (all PASS):** 63 application tables + `alembic_version`, all with row-level security; 159 policies; 92 triggers; 39 INAIVO functions (5 approval workflows); 3 security-invoker reconciliation views; 124 foreign keys, 198 indexes, 5 exclusion constraints; zero tenant columns; exactly the four roles; `anon`/`authenticated` hold no privilege on any table or INAIVO function; `inaivo_app` is `NOLOGIN`, not superuser, no BYPASSRLS; six private buckets with size and type limits; `storage.objects` has RLS and no policies. Business tables are empty.
**Write-path tests that stored nothing** (always-aborted transactions): `verify_rollback.sql` (`VERIFY_OK`) and `verify_rls_rollback.sql` (`RLS_OK`, run as the real `inaivo_app`, `anon` and `authenticated`), then every table re-counted: all empty.

**Supabase security advisor (after applying):** (1) INFO `alembic_version` has RLS and no policy: intentional. (2) WARN: 26 INAIVO functions with a mutable `search_path`: investigated in `docs/SECURITY.md`; the fix is proposed migration 0006 (`backend/alembic/proposed/`), dry-run on the live schema and **not applied**. (3) WARN: Supabase's own `rls_auto_enable()` callable by `anon`/`authenticated`: analysed in `docs/SECURITY.md`; an optional revoke script is provided and **not applied**.
