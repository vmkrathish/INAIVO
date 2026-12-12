#!/bin/zsh
# Runs the API locally against a DISPOSABLE local Postgres database (default: inaivo_test) so the React app on http://localhost:5173 can be developed and
# tested without touching the hosted API or the production Supabase project.
#
#   backend/scripts/run_local_api.sh            # API on http://127.0.0.1:8001
#
# It refuses to start if the database is not on localhost, ignores backend/.env (which points at production), switches storage / SMS integrations off,
# and creates a random JWT secret for each run. The throw-away role passwords below are the same local-only ones the test suite uses.
set -eu
cd "$(dirname "$0")/.."
DB_NAME="${LOCAL_DB_NAME:-inaivo_test}"
export DATABASE_URL="postgresql+psycopg://inaivo_app:app_pw@localhost:5432/${DB_NAME}"
export MIGRATION_DATABASE_URL="postgresql+psycopg://inaivo_owner:owner_pw@localhost:5432/${DB_NAME}"
case "$DATABASE_URL" in *@localhost:*|*@127.0.0.1:*) ;; *) echo "Refusing to run: the database must be on localhost."; exit 1 ;; esac
# Opt-in, read-only: INAIVO_IMAGE_SOURCE=supabase-readonly keeps the SUPABASE_URL / SUPABASE_SERVICE_ROLE_KEY exported in YOUR shell so existing images load through the normal signed-link
# pipeline. The key is never read from a file, and the app can then only create signed download links (see ReadOnlySupabaseStorage). Anything else leaves storage switched off.
if [ "${INAIVO_IMAGE_SOURCE:-}" = "supabase-readonly" ]; then
  [ -n "${SUPABASE_URL:-}" ] && [ -n "${SUPABASE_SERVICE_ROLE_KEY:-}" ] || { echo "Export SUPABASE_URL and SUPABASE_SERVICE_ROLE_KEY in this terminal first."; exit 1; }
  export LOCAL_STORAGE_READONLY=true
else
  export SUPABASE_URL="" SUPABASE_SERVICE_ROLE_KEY="" LOCAL_STORAGE_READONLY=false
fi
export NOTIFY_PROVIDER=""
export SCHEDULER_SECRET=""                      # the scheduled-reminder endpoint stays off locally unless you set one yourself
export JWT_SECRET="$(python3 -c 'import secrets; print(secrets.token_urlsafe(48))')"
export ENV=development RATE_LIMIT_ENABLED=false
# Development-only image source: none unless you export LOCAL_IMAGE_DIR yourself (an absolute path outside any Git repository). No INAIVO folder outside the project is ever assumed.
export LOCAL_IMAGE_DIR="${LOCAL_IMAGE_DIR:-}"
echo "INAIVO local API -> database '${DB_NAME}' on localhost (never production). Stop with Ctrl+C."
ARGS=(); [ -n "${RELOAD:-}" ] && ARGS=(--reload --reload-dir app)     # dev.sh sets RELOAD=1: backend code changes are picked up without a manual restart
exec python3 -m uvicorn app.main:create_app --factory --host 127.0.0.1 --port "${PORT:-8001}" "${ARGS[@]}"
