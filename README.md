# INAIVO

Distribution management for agencies: catalogue, customers, inventory, orders, invoices, route dispatch, deliveries, collections, returns and approvals. Clients: **Flutter Android app** and **React web app**.

## Architecture (the only supported one)

```
Flutter Android APK ─┐
                     ├──▶  Render (FastAPI, the only backend)  ──▶  Supabase PostgreSQL  (authoritative data)
React web app ───────┘                                      └──▶  Supabase Storage     (authoritative files, private buckets)
```

- **Render** runs the FastAPI service in `backend/` (authentication, authorization, business rules, signed file links). It is the only thing that holds database credentials and the Supabase service-role key.
- **Supabase PostgreSQL** is the single source of truth: agency, users, customers and outstanding balances, suppliers, products, inventory, orders, invoices, route dispatch, deliveries, payment collections, returns, notifications, settings, file references.
- **Supabase Storage** holds every uploaded file in private buckets (`agency-assets`, `product-images`, `invoice-pdfs`, `return-evidence`, `user-avatars`, `announcement-assets`). A file row in `file_assets` records bucket, path, owner, type and size.
- The apps never talk to Supabase directly and never hold a Supabase key. Every protected read and write goes through Render.
- Nothing needs a developer computer to be switched on. This repository is for source code, tests and building the apps.

### Files and photos
Upload: app → `POST /api/v1/files/upload-url` (Render checks role, purpose, type, size) → app uploads to the short-lived signed URL in Supabase Storage → `POST /api/v1/files/{id}/confirm` (Render verifies the object exists and records it).
Download: app → Render (authorizes the user for that file) → short-lived signed URL → file. Buckets are never public.

## Repository layout
`backend/` FastAPI, Alembic and SQL migrations (`backend/alembic/proposed/*.sql`), tests · `apps/web/` React (Vite) · `apps/mobile/` Flutter · `packages/` shared domain rules, contracts, UI tokens · `docs/` documentation · `scripts/` operations helpers.

## API address of each client
| Client | Production default | Override (only for another https API) |
|---|---|---|
| Flutter APK / any Flutter build | `https://inaivo.onrender.com` (`apps/mobile/lib/data/api_client.dart`) | `--dart-define=API_BASE=https://…` (a release build ignores anything that is not https) |
| React production build | `https://inaivo.onrender.com` (`apps/web/src/lib/api.ts`) | `VITE_API_BASE_URL` at build time |
| React dev server (`pnpm dev:web`) | proxies `/api` to Render (`apps/web/vite.config.ts`) | `API_PROXY` |

## Environment variables (names only; values live in Render and are never committed)
Render service: `DATABASE_URL` (runtime role `inaivo_app`, subject to row-level security) · `SUPABASE_URL` · `SUPABASE_SERVICE_ROLE_KEY` · `JWT_SECRET` · `CORS_ORIGINS` · `ENV=production` · `RATE_LIMIT_ENABLED` · `PYTHON_VERSION`. `MIGRATION_DATABASE_URL` (owner) is used only when a person runs migrations from their own terminal. See `backend/.env.example`. `backend/.env` is git-ignored; never paste it anywhere.
The web and mobile apps hold no secret. Development-only settings (`LOCAL_IMAGE_DIR`, `LOCAL_STORAGE_READONLY`) are refused when `ENV=production`.

## Run Flutter Web in development

    scripts/flutter_web.sh

Always `http://localhost:5180` (the only dev origin Render allows), always the production API on Render. In a VS Code terminal of this workspace a plain `flutter run -d chrome` is routed through the same launcher. Details: `docs/CONNECTION_SETUP.md`.

## Accounts and sign-in
Sign-in is by phone number or email and a password (Argon2id), with short-lived JWT access tokens and rotating refresh tokens. The first Administrator is created once with `python -m app.cli create-admin` (prompts for the password). Administrators create Office, Salesman and Customer accounts in the app; forgotten passwords go through *Request Password Reset* and an Administrator's approval (`docs/PASSWORD_RESET.md`). No account, phone number or password is stored in this repository.

## Production migrations
SQL migrations are in `backend/alembic/proposed/NNNN_name.up.sql` and `.down.sql`; the production ledger is Supabase's migration list. Procedure:
1. Back up (below) and keep the file. The Supabase **Free** plan has no automatic backup or point-in-time recovery.
2. Read the migration; confirm its dependencies are applied (ledger) and that it only adds or changes what it says. Financial and stock history is never deleted.
3. Run it on a disposable local copy first (the test suite applies every migration to a fresh database).
4. Apply to production (Supabase SQL / `apply_migration`), then confirm with `backend/scripts/verify_schema.sql`.
5. Only then deploy the Render code that needs it. Code and schema must never be out of order: new code first would call missing objects, a destructive migration first would break running code.

## Backup and recovery
`scripts/backup_restore_verify.sh` (run in your own terminal; asks for the production connection string with hidden input) makes a custom-format `pg_dump` into `build/backups/<timestamp>/`, records size and SHA-256, restores it into a scratch local database and compares row counts. It never writes to production. Storage files are copied separately by the same script when given the service key. Upgrading Supabase to a plan with daily backups or point-in-time recovery is recommended for a business that depends on this data.

## Deployment and release
- **Backend:** Render deploys automatically from `main` (`rootDir backend/`, `pip install -r requirements.txt`, `uvicorn app.main:app`). Health: `/api/v1/health` (process) and `/api/v1/health/ready` (database, schema, storage).
- **Web:** `pnpm build:web` → `apps/web/dist`, hosted on Vercel (`vercel.json`).
- **Android APK:** `cd apps/mobile && flutter build apk --release --no-tree-shake-icons`; signing in `docs/ANDROID_BUILD.md`. The APK talks to Render only.
- CI (`.github/workflows/ci.yml`) only tests; it deploys nothing.

## Build and test commands
```bash
pnpm install && pnpm build:web              # React production build
cd apps/mobile && flutter pub get && flutter analyze && flutter test
cd apps/web && pnpm exec vitest run          # web unit tests
cd backend && pytest                         # backend tests, see below
```
Backend tests need a **disposable local PostgreSQL** with an owner role and an app role (`backend/docker/init-db.sh`); the suite wipes and rebuilds that database on every run, which is why it is pinned to localhost and can never reach Render or Supabase. It exists only for automated testing.
`backend/scripts/verify_schema.sql`, `verify_rollback.sql` and `verify_rls_rollback.sql` are read-only checks for a Supabase database.

## Documentation
`docs/ARCHITECTURE.md` · `DATABASE.md` · `SECURITY.md` · `CONNECTION_SETUP.md` (Supabase and Render configuration) · `ANDROID_BUILD.md` · `PASSWORD_RESET.md` · `IMPLEMENTATION_STATUS.md` · `user-manual/`.
