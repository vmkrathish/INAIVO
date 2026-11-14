# Connecting FastAPI to your Supabase project

Your project reference is `kkelgkxcabujmqmqhxta` (an identifier, not a secret; Seoul, `ap-northeast-2`). You need **three different credentials**, and they must stay in `backend/.env` only: never in React, Flutter, GitHub, chat or logs.

| Purpose | Role | Where it comes from | `.env` variable |
|---|---|---|---|
| Migrations and the one-time admin bootstrap | `postgres` (the owner) | the database password (Dashboard → Project Settings → Database → reset it if you do not have it) | `MIGRATION_DATABASE_URL` |
| The running API | `inaivo_app` (restricted, subject to row-level security) | a password **you choose** and set with SQL (below) | `DATABASE_URL` |
| Storage signed URLs | the Supabase **secret key** | Dashboard → Project Settings → API Keys → *Publishable and secret API keys* (or the *Legacy* tab's `service_role`) | `SUPABASE_SERVICE_ROLE_KEY` |

The backend **refuses to start** if `DATABASE_URL` uses an owner or superuser role, if `MIGRATION_DATABASE_URL` uses `inaivo_app`, or if the two are identical. Alembic never falls back to `DATABASE_URL`. The runtime role cannot create, alter or drop anything (tested), so it holds no migration privileges.

## 1. Set the runtime role's password (once)
Generate one: `python3 -c "import secrets;print(secrets.token_urlsafe(24))"`. In the Supabase **SQL editor** run (with your value):
```sql
alter role inaivo_app with login password '<the generated password>';
```
(The role was created `NOLOGIN` by migration 0003; this is the only step that gives it a password, and the password is stored nowhere in this repository.)

## 2. Connection strings (Dashboard → **Connect**)
Copy the **host** shown there (it contains your region). Both strings below use the pooler; the user name is `<role>.<project reference>`.
```
# owner / migrations: SESSION pooler, port 5432 (IPv4 compatible)
MIGRATION_DATABASE_URL=postgresql://postgres.kkelgkxcabujmqmqhxta:<DATABASE_PASSWORD>@<POOLER_HOST>:5432/postgres
# runtime API: TRANSACTION pooler, port 6543
DATABASE_URL=postgresql://inaivo_app.kkelgkxcabujmqmqhxta:<INAIVO_APP_PASSWORD>@<POOLER_HOST>:6543/postgres
```
- Plain `postgresql://` strings from the dashboard are fine; the backend converts them to the `psycopg` driver URL.
- A password containing `@ : / # ?` or `%` must be URL-encoded: `python3 -c "import urllib.parse,getpass;print(urllib.parse.quote(getpass.getpass(),safe=''))"`.
- The direct host `db.kkelgkxcabujmqmqhxta.supabase.co` is IPv6-only on some plans; use the pooler unless you know your network has IPv6 (check Supabase's current documentation).
- If the transaction pooler ever misbehaves, point `DATABASE_URL` at the session pooler (port 5432) instead; the code works with both (it disables server-side prepared statements and sets `statement_timeout` per transaction).

## 3. Storage and the rest
```
SUPABASE_URL=https://kkelgkxcabujmqmqhxta.supabase.co
SUPABASE_SERVICE_ROLE_KEY=<sb_secret_... or the legacy service_role key>
JWT_SECRET=<python3 -c "import secrets;print(secrets.token_urlsafe(64))">
CORS_ORIGINS=http://localhost:5173
ENV=development
```
New-format keys (`sb_secret_...`) are sent only in the `apikey` header, as Supabase requires; legacy JWT keys are sent in both headers. The six buckets already exist (migration 0004).

## 4. Keep it out of GitHub
```bash
cp backend/.env.example backend/.env && chmod 600 backend/.env
git check-ignore -v backend/.env           # must print the .gitignore rule that ignores it
git ls-files | grep -i '\.env' ; true      # must list only backend/.env.example
```

## 5. Verify, in this order (from `backend/`, venv active)
```bash
alembic current                          # expect:  0005 (head)      (uses MIGRATION_DATABASE_URL, the owner)
python -m app.cli check-connection       # database, runtime role, DDL refusal, RLS structure, write path (rolled back), Storage, health/readiness
python -m app.cli check-connection --full
uvicorn app.main:app --port 8000         # then, in a second terminal:
python -m app.cli check-connection --url http://localhost:8000
```
| Check | What it proves |
|---|---|
| PostgreSQL connection (runtime role) | `DATABASE_URL` works; shows database, role and version |
| runtime role is restricted / cannot run DDL / cannot read `alembic_version` | `inaivo_app` is not an owner: CREATE, ALTER, DROP and CREATE SCHEMA are refused |
| row-level security on every table; no public API access | structural RLS; `anon`/`authenticated` hold nothing |
| runtime write path (rolled back) | the app role can write (an audit row), then rolls it back |
| migrations at head; migration role differs from runtime role | `alembic_version` = head, read through the owner connection |
| `--full`: RLS enforcement per role | the always-aborted RLS script (customer, office, salesman, admin, `anon`, `authenticated`) |
| `--full`: invariants | the always-aborted stock / wallet / packaging / approval script |
| Storage reachable, six private buckets, signed upload URL | `SUPABASE_URL` and the key work; buckets private |
| `--full`: signed upload, signed download, tampered URL refused, cleanup | a ~70-byte test image is uploaded to `agency-assets/connection-check/`, read back, then **deleted** (it tells you if deletion failed) |
| FastAPI health and readiness | the app boots with this configuration; readiness queries the database |

Nothing is left behind: the write and security tests are rolled back, and `--full` removes its test object. Paste the output (it contains no secrets) and I will interpret it.

## If something fails
| Message | Likely cause |
|---|---|
| `password authentication failed` | wrong password, or an unencoded special character |
| `Tenant or user not found` | the user is not `<role>.<project reference>` |
| `could not translate host name` / timeout | wrong host, or no IPv6 on a direct connection: use the pooler |
| `permission denied` on a table | you connected as the wrong role (runtime vs owner) |
| Storage `401` / `Invalid JWT` | wrong key, or a new-format key sent as Bearer (the backend already avoids this) |
| `MIGRATION_DATABASE_URL must be the owner role` | you pasted the `inaivo_app` string into the migration variable |
This table is general guidance, not verified against your project.
