# INAIVO

*Trade Smarter. Grow Together.* Distribution • Retail • Billing • Business.
A **single-agency** application for SRS Agency (Sri Amma Agency). Agency name, logo, GSTIN, address, products, prices and customers are data entered in the running app; none of it is in the code. Four roles only: `ADMIN`, `OFFICE_STAFF`, `SALESMAN`, `CUSTOMER`.

## Stack
Flutter (mobile) · React + TypeScript + Vite (web) · FastAPI + Python 3.12 · Supabase PostgreSQL (SQLAlchemy 2, Alembic, Pydantic v2) · Supabase Storage (private buckets, signed URLs) · JWT + rotating refresh tokens + Argon2id, managed by FastAPI (not Supabase Auth) · pytest, Vitest, Playwright.

## Layout
`backend/` API, migrations (`alembic/sql/*.sql`), scripts · `apps/web/` React · `apps/mobile/` Flutter · `packages/domain` TypeScript packaging rules · `packages/contracts` Zod schemas · `packages/ui-tokens` design tokens · `docs/`.

## Prerequisites
Python 3.12 · Node 22.18+ and pnpm 9 (`npm i -g pnpm`) · Flutter 3.22+ (mobile) · a Supabase project (or Docker for a local database).

## Connecting to Supabase (exact steps: `docs/CONNECTION_SETUP.md`)
The schema, security rules and six private buckets (migrations 0001-0005) are already applied to the INAIVO project. You configure three credentials in `backend/.env` (never committed): the owner connection for migrations, the restricted `inaivo_app` connection for the running API, and the Storage secret key. Then, from `backend/`:
```bash
alembic current                                  # expect: 0005 (head)
python -m app.cli check-connection --full        # PostgreSQL, runtime role, RLS per role, Storage signed URLs, health/readiness
python -m app.cli create-admin                   # the first Administrator (one-time, prompts for a password)
```
For a fresh (non-Supabase) database run `alembic upgrade head` instead. Do **not** apply anything in `backend/alembic/proposed/` (migration 0006 awaits approval).

## Backend (VS Code terminal)
```bash
cd backend
python3 -m venv .venv && source .venv/bin/activate
pip install -r requirements-dev.txt
cp .env.example .env                 # then edit .env
alembic upgrade head
uvicorn app.main:app --reload        # http://localhost:8000
```
API docs: http://localhost:8000/api/docs · health: http://localhost:8000/api/v1/health · readiness: http://localhost:8000/api/v1/health/ready

Local database instead of Supabase: `docker compose up -d` (in `backend/`; creates the owner and app roles) and point both URLs at `localhost:5432` (`inaivo_owner` / `inaivo_app`).

## Web
```bash
pnpm install                         # from the project root
pnpm dev:web                         # http://localhost:5173 (proxies /api to :8000)
```
Sign in with the administrator's phone (or email) and password. Accounts for staff, salesmen and customers are created by the administrator (customers can also be created by office staff).

## Mobile (Flutter)
```bash
cd apps/mobile
flutter create . --platforms=android,ios    # once: generates android/ and ios/
rm -f test/widget_test.dart
flutter pub get
flutter run                                  # Android emulator reaches the API at http://10.0.2.2:8000
flutter run --dart-define=API_BASE=http://localhost:8000          # iOS simulator
flutter run --dart-define=API_BASE=http://<your-Mac-LAN-IP>:8000  # physical device
```

## Environment variables (names only; see `backend/.env.example`)
`DATABASE_URL` · `MIGRATION_DATABASE_URL` · `SUPABASE_URL` · `SUPABASE_SERVICE_ROLE_KEY` · `JWT_SECRET` · `CORS_ORIGINS` · `ENV` · `DB_POOL_SIZE` · `DB_MAX_OVERFLOW` · `DB_STATEMENT_TIMEOUT_MS`. The service-role key and database passwords stay in the backend environment only.

## Migrations
`alembic upgrade head` · `alembic downgrade -1` (reverses the last step; the bucket step and the function-privilege step are deliberate no-ops: Supabase forbids deleting buckets with SQL, and restoring PUBLIC execute would weaken security) · `alembic current`. Take a backup before any production migration. Details: `docs/DATABASE.md`.

## Storage buckets (all private; access only through signed URLs from the API)
`agency-assets` logo · `product-images` catalogue photos · `invoice-pdfs` generated invoices · `return-evidence` return photos · `user-avatars` profile images · `announcement-assets` announcement attachments. Create them with the migration, or with `python -m app.cli ensure-buckets`.

## Tests
```bash
cd backend && source .venv/bin/activate
# a disposable local PostgreSQL with owner + app roles (see backend/docker/init-db.sh); this database is wiped on every run
export TEST_DATABASE_URL=postgresql+psycopg://inaivo_app:<app password>@localhost:5432/inaivo_test
export TEST_MIGRATION_DATABASE_URL=postgresql+psycopg://inaivo_owner:<owner password>@localhost:5432/inaivo_test
pytest                                       # 90 tests (INAIVO_TEST_PROPOSED=1 pytest also applies proposed 0006)
cd .. && pnpm test                           # domain rules (TypeScript, 23 tests)
pnpm test:web                                # web unit tests (8)
# browser test: backend running, an administrator created, then
cd apps/web && npx playwright install chromium && E2E_PHONE=<admin phone> E2E_PASSWORD=<admin password> pnpm e2e
cd ../mobile && flutter test                 # not yet run
```
Supabase verification that stores nothing (SQL editor): `backend/scripts/verify_schema.sql` (read-only; every row PASS), `verify_rollback.sql` (stock, wallet, packaging rules; expect an error starting `VERIFY_OK`) and `verify_rls_rollback.sql` (the four roles, `anon` and `authenticated`; expect an error starting `RLS_OK`).

## Build
`pnpm build:web` → `apps/web/dist` · `cd apps/mobile && flutter build apk`.

## Status (13 Nov 2026) — see `docs/IMPLEMENTATION_STATUS.md`
Done and tested: the database (63 tables, constraints, triggers, approval functions, row-level security), authentication, agency profile, user creation, approved-catalogue read with proportional prices, signed-URL file handling, web sign-in/profile/products/logo screens. **Not built yet:** the API for orders, invoices, stock, delivery, collections, returns/wallet, notifications, reports; most web and all real mobile screens.

## Known limitations
The database objects and buckets are verified on the live Supabase project, but the **FastAPI-to-Supabase connection and Storage signed-URL calls are not verified live** (the authoring environment has no database password or service-role key): run `python -m app.cli check-connection` after configuring `backend/.env`. Flutter code has never been compiled. Push (FCM) and the outbox worker were removed with the old design and are not yet re-built on the new tables.
