# INAIVO

Distribution management for agencies: catalogue, customers, inventory, orders, invoices, route dispatch, deliveries, collections, returns and approvals. Clients: **Flutter Android app** and **React web app**.


### Files and photos
Upload: app → `POST /api/v1/files/upload-url` (Render checks role, purpose, type, size) → app uploads to the short-lived signed URL in Supabase Storage → `POST /api/v1/files/{id}/confirm` (Render verifies the object exists and records it).
Download: app → Render (authorizes the user for that file) → short-lived signed URL → file. Buckets are never public.

## Repository layout
`backend/` FastAPI, Alembic and SQL migrations (`backend/alembic/proposed/*.sql`), tests · `apps/web/` React (Vite) · `apps/mobile/` Flutter · `packages/` shared domain rules, contracts, UI tokens · `docs/` documentation · `scripts/` operations helpers.

## Environment variables (names only; values live in Render and are never committed)
Render service: `DATABASE_URL` (runtime role `inaivo_app`, subject to row-level security) · `SUPABASE_URL` · `SUPABASE_SERVICE_ROLE_KEY` · `JWT_SECRET` · `CORS_ORIGINS` · `ENV=production` · `RATE_LIMIT_ENABLED` · `PYTHON_VERSION`. `MIGRATION_DATABASE_URL` (owner) is used only when a person runs migrations from their own terminal. See `backend/.env.example`. `backend/.env` is git-ignored; never paste it anywhere.
The web and mobile apps hold no secret. Development-only settings (`LOCAL_IMAGE_DIR`, `LOCAL_STORAGE_READONLY`) are refused when `ENV=production`.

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
