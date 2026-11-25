# Implementation status — 13 November 2026

## Supabase (project `kkelgkxcabujmqmqhxta`, organization INAIVO, Seoul)
| Item | State |
|---|---|
| Project identity | Reference confirmed by the owner and re-verified immediately before the first write |
| Migrations 0001 to 0005 applied | **Done and verified live** (`alembic_version` = 0005) |
| 63 tables, 159 policies, 92 triggers, 39 functions, views, indexes, constraints | **Verified live** (`verify_schema.sql`, all PASS) |
| Six private buckets, no `storage.objects` policies | **Verified live** |
| RLS as the real runtime role, `anon` and `authenticated` | **Verified live**, rollback-only (`RLS_OK`) |
| Stock, wallet, packaging, approval invariants | **Verified live**, rollback-only (`VERIFY_OK`); all tables re-counted empty afterwards |
| Business data / user accounts created | **None** (the first Administrator is yours to create) |
| FastAPI → Supabase PostgreSQL | **Not verified**: needs your local `backend/.env`; run `python -m app.cli check-connection --full` (see `docs/CONNECTION_SETUP.md`) |
| FastAPI → Supabase Storage (signed URLs) | **Not verified live**; request shapes tested with a mock transport |
| React / Flutter → FastAPI against Supabase | Not tested (web tested against a local database; Flutter never compiled) |
| `inaivo_app` login password | Not set (you set it in the SQL editor; see README) |
| Proposed migration 0006 (search_path hardening) | **Prepared, tested locally (90 tests on 0005 and with 0006), dry-run on the live schema in an aborted transaction; NOT applied** (awaiting approval) |
| `rls_auto_enable()` | Analysed; remediation proven in an aborted transaction; optional script provided; **NOT applied** (Supabase-owned object, your decision) |
| Runtime vs owner connection separation | Enforced in code (refuses owner as runtime, runtime role for migrations, identical URLs) and tested |

## Implemented and tested (local PostgreSQL 16, real roles)
| Area | Evidence |
|---|---|
| 63-table schema, enums, composite circular FK, FK indexes, no tenant columns, four roles | `test_schema.py` (6) |
| Stock, wallet, price, packaging, approval, invoice, status, reminder, audit invariants incl. 6-thread concurrency | `test_invariants.py` (28) |
| Row-level security for all four roles | `test_rls.py` (8) |
| Login by phone or email, lockout, rate limit, refresh rotation and reuse, logout, forged tokens, devices | `test_api_auth.py` (10) |
| Role permissions, agency profile, user creation, catalogue with proportional prices, file upload/confirm/download rules, logo | `test_api_access.py` (10) |
| Headers, CORS, request ids, redaction, health/readiness, admin bootstrap | `test_http_and_cli.py` (6) |
| Connection configuration, role separation, owner-only Alembic, storage key headers, the extended connection check (incl. rollback-only RLS/invariant scripts and a signed-URL round trip against a fake Storage) | `test_connection_config.py` (9) |
| search_path hardening and temp-table shadowing demonstration; runtime role cannot run DDL | `test_search_path.py` (4) |
| Python ↔ TypeScript rule parity (shared vectors), Decimal money | `test_domain.py` (3) + `pnpm test` (23) |
| API ↔ Zod contract | `test_contract.py` (5) |
| Migrations 0001-0005 upgrade → downgrade → upgrade through Alembic (every run) | test fixture |
| Web: build, unit tests (8), Playwright (3: redirect, wrong password, admin sign-in → profile saved → products → sign out) | run against the real backend |
| Rollback-only write verification script | run locally: all invariants enforced, 0 rows stored |

## Not tested / blocked
- FastAPI connections to Supabase (see top). Flutter (never compiled). Web logo upload end to end (needs real storage; backend side is tested with a mock). Dependency audit on the new requirement set (re-run `pip-audit`).

## Not implemented (previously built on the old tenant schema, removed)
Orders, stock-inward and approval endpoints, wallet/returns endpoints, shop stock, notifications (outbox, FCM, WebSocket), invoices/PDF, delivery, collections, settlement, reports, complaints, announcements, salesman and customer screens. The **database for all of these exists and is tested**; the API and screens remain to be built.

## Known issues / open decisions
See `docs/DATABASE.md` (decisions for the owner) and `docs/SECURITY.md` (remaining risks).

## Google sign-in removed; admin-managed password reset requests (23 November 2026)
- Google sign-in (and its Firebase Authentication use) is removed from the backend (`/auth/google`), React and Flutter. `user_identities` (migration 0009, applied earlier, 0 rows) is left in the database untouched; dropping it needs a separate approval.
- Sign-in is phone or email plus password only. "Forgot password?" is replaced by **Request Password Reset**: a public request that an administrator reviews. See `docs/PASSWORD_RESET.md`.

## Deferred requirement: push notifications (Firebase Cloud Messaging) — NOT started
- FCM for Android, Web and later iOS.
- Notification types: booking, order, payment, chat, reminder, system.
- Notification history with read/unread state and unread counts, deep links into the relevant screen, and multi-device token management (one person, several devices; tokens move on account switch and are removed on logout).
- Architecture already compatible: `device_tokens` table and `claim_device_token()`, `POST/DELETE /auth/devices`, `outbox_events` and the worker, `notifications` table, optional `requirements-fcm.txt` (`firebase-admin`). The Firebase client packages are in the Flutter app but unused, and the Android build removes their notification permissions until this phase.

## Product field-level approval (2026-11-25)
- Admin: everything immediate. Office staff: name, HSN code and image immediate; brand (and so category/manufacturer), description, barcode, packaging (pieces per case, half, quarter) and every price go to an administrator as a `product_change_requests` row or a PENDING `product_prices` row. Mixed edits save the immediate part and queue the rest. Salesman and customer cannot write (403; RLS and triggers also refuse).
- A pending request never touches the approved product, price, stock or invoices. Approve re-checks the product (409 `STALE_REQUEST` unless the admin acknowledges), applies only the requested fields, audits old/new values and notifies the requester. Reject records admin, time and optional reason.
- Notifications: `GET /notifications`, `POST /notifications/read-all`, `POST /notifications/{id}/read`; dashboard card (web and mobile), polled every 30 s.
- Dashboard godown card: pieces, plus `godownCases` and `godownLoosePieces` computed per product (floor / mod of its own pack size), shown as mixed-pack cases.
- Migration 0036 applied to production. Web, mobile and API behave the same.
