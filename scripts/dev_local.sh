#!/usr/bin/env bash
# INAIVO LOCAL development stack: every app talks to a LOCAL API on a LOCAL throw-away database (inaivo_local_dev). Never production.
#
#     scripts/dev_local.sh api       # local API on http://127.0.0.1:8001 (builds/seeds inaivo_local_dev on first use; order flow ON in that database only)
#     scripts/dev_local.sh flutter   # Flutter Web on http://localhost:5180 -> the local API
#     scripts/dev_local.sh web       # React on http://localhost:5174 -> the local API
#     scripts/dev_local.sh reset     # drop the LOCAL database inaivo_local_dev (stop the API first); the next `api` rebuilds it from the current SQL and re-seeds it
#     scripts/dev_local.sh status    # what is listening where
#
# The production launcher (scripts/flutter_web.sh) is unchanged and still points at Render. Stop it first: both use port 5180.
# Sign-in accounts for the local database: .dev/dev_accounts.txt (git-ignored, mode 600). backend/.env (production) is never used for the database.
set -euo pipefail
ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
DB=inaivo_local_dev
API_PORT=8001
API_URL="http://127.0.0.1:${API_PORT}"
OWNER_URL="postgresql+psycopg://inaivo_owner:owner_pw@localhost:5432/${DB}"
APP_URL="postgresql+psycopg://inaivo_app:app_pw@localhost:5432/${DB}"

busy() { lsof -nP -iTCP:"$1" -sTCP:LISTEN -t 2>/dev/null | head -1 || true; }
need_free() { local o; o="$(busy "$1")"; if [ -n "$o" ]; then echo "INAIVO: port $1 is already in use by process $o:" >&2; ps -p "$o" -o pid=,command= | cut -c1-160 >&2; echo "Stop it and run this again." >&2; exit 1; fi; }
real_flutter() { local d; IFS=: read -ra DIRS <<< "$PATH"; for d in "${DIRS[@]}"; do [ "$d" = "$ROOT/scripts/bin" ] && continue; [ -x "$d/flutter" ] && { echo "$d/flutter"; return; }; done; echo "INAIVO: flutter not found on PATH." >&2; exit 127; }

wait_api() { local i; for i in $(seq 1 90); do curl -s -o /dev/null "$API_URL/" && return 0; [ "$i" = 1 ] && echo "INAIVO: waiting for the local API at $API_URL (start it with: scripts/dev_local.sh api)..."; sleep 2; done; echo "INAIVO: the local API did not answer." >&2; exit 1; }

case "${1:-}" in
  api)
    need_free "$API_PORT"
    command -v psql >/dev/null || { echo "INAIVO: psql (local PostgreSQL) is required." >&2; exit 1; }
    pg_isready -q -h localhost || { echo "INAIVO: local PostgreSQL is not running on localhost:5432." >&2; exit 1; }
    cd "$ROOT/backend"
    if ! psql -h localhost -U inaivo_owner -d postgres -Atc "select 1 from pg_database where datname='${DB}'" | grep -q 1; then
      echo "INAIVO: creating local database ${DB} and building its schema (one time)..."
      psql -h localhost -U inaivo_owner -d postgres -qc "create database ${DB} owner inaivo_owner"
      TEST_DATABASE_URL="$APP_URL" TEST_MIGRATION_DATABASE_URL="$OWNER_URL" INAIVO_TEST_IDENTITY=off python3 -m pytest tests/test_zz_e_create_bill_access.py::test_role_grants_for_ordering -q -p no:cacheprovider >/dev/null
    fi
    # Local only: these three variables point every script at the local database; ENV is never production.
    export DATABASE_URL="$APP_URL" MIGRATION_DATABASE_URL="$OWNER_URL" ENV=development SUPABASE_URL="" SUPABASE_SERVICE_ROLE_KEY=""
    python3 scripts/seed_dev_accounts.py
    python3 scripts/seed_dev_ordering.py
    LOCAL_DB_NAME="$DB" PORT="$API_PORT" RELOAD="${RELOAD:-}" exec zsh scripts/run_local_api.sh ;;
  flutter)
    need_free 5180
    wait_api
    cd "$ROOT/apps/mobile"
    echo "INAIVO Flutter Web -> http://localhost:5180   API: $API_URL (LOCAL database ${DB}, never production)"
    exec env INAIVO_FLUTTER_WEB_LAUNCHER=1 "$(real_flutter)" run -d "${DEVICE:-chrome}" --web-port 5180 --web-hostname localhost --dart-define="API_BASE=$API_URL" ;;
  web)
    need_free 5174
    wait_api
    cd "$ROOT"
    echo "INAIVO React -> http://localhost:5174   API: $API_URL (LOCAL database ${DB}, never production)"
    exec env API_PROXY="$API_URL" VITE_API_BASE_URL= pnpm --filter @inaivo/web exec vite --port 5174 --strictPort ;;
  reset)
    need_free "$API_PORT"
    [ "$DB" = inaivo_local_dev ] || { echo "INAIVO: refusing: reset only drops inaivo_local_dev" >&2; exit 1; }
    psql -h localhost -U inaivo_owner -d postgres -qc "drop database if exists ${DB} with (force)"
    echo "INAIVO: local database ${DB} dropped. Run scripts/dev_local.sh api to rebuild and re-seed it." ;;
  status)
    for p in 5173 5174 5180 "$API_PORT"; do o="$(busy "$p")"; if [ -n "$o" ]; then echo "port $p: in use by process $o"; else echo "port $p: free"; fi; done ;;
  *) echo "usage: scripts/dev_local.sh api|flutter|web|reset|status" >&2; exit 2 ;;
esac
