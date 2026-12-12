#!/usr/bin/env bash
# INAIVO manual production backup with integrity + restoration proof (Free-plan Supabase has no automatic backup or PITR).
#   Run in YOUR terminal:   scripts/backup_restore_verify.sh
# It asks for the production connection string of a role that can read every table (the Supabase `postgres` role) with hidden input: it is never
# echoed, logged or written to disk. The production session is READ-ONLY. All output goes to build/backups/<timestamp>/ inside the project (git-ignored, mode 700).
# Steps: 1) pg_dump (custom format, public schema)  2) size + SHA-256  3) pg_restore --list (archive readable)  4) restore into a NEW local scratch database
#        5) compare row counts table by table (source vs restore)  6) PASS/FAIL file  7) optional Storage copy (needs the service key, also hidden input).
# Test the script itself without production:  BACKUP_SOURCE_URL=postgresql://.../inaivo_ui SKIP_STORAGE=1 scripts/backup_restore_verify.sh
set -euo pipefail
export PATH=/opt/homebrew/bin:/usr/local/bin:$PATH
ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
STAMP="$(date +%Y%m%d-%H%M%S)"; OUT="$ROOT/build/backups/$STAMP"; mkdir -p "$OUT"; chmod 700 "$ROOT/build/backups" "$OUT"
SRC="${BACKUP_SOURCE_URL:-}"
if [ -z "$SRC" ]; then read -rsp "Production connection string, direct or session mode, not the transaction pooler (hidden): " SRC || true; echo; fi
# The credential must never appear in a command line (visible to every local user through `ps`): the URI is validated by scripts/lib/pg_uri.py, which reads it
# from STDIN (a pipe, not argv) and prints libpq-style assignments only if EVERY check passed. A failure aborts here, before any database command, and names
# the failed check without ever echoing the value. (An earlier version used eval "$(...)", which swallowed the validator's failure and ran on with unset variables.)
PARSED="$(printf '%s' "$SRC" | python3 -I "$ROOT/scripts/lib/pg_uri.py")" || { echo "ABORT: no database command was run. Fix the connection string and run the script again."; rmdir "$OUT" 2>/dev/null; exit 1; }
unset SRC
eval "$PARSED"; unset PARSED
for v in SRC_PGHOST SRC_PGPORT SRC_PGUSER SRC_PGPASSWORD SRC_PGDATABASE SRC_PGSSLMODE; do
  [ -n "${!v:-}" ] || { echo "ABORT: internal error, $v is empty after validation; no database command was run."; rmdir "$OUT" 2>/dev/null; exit 1; }
done
echo "connection accepted: host=$SRC_PGHOST port=$SRC_PGPORT user=$SRC_PGUSER database=$SRC_PGDATABASE sslmode=$SRC_PGSSLMODE (password not shown)"
srcpg() { PGHOST="$SRC_PGHOST" PGPORT="$SRC_PGPORT" PGUSER="$SRC_PGUSER" PGPASSWORD="$SRC_PGPASSWORD" PGDATABASE="$SRC_PGDATABASE" PGSSLMODE="$SRC_PGSSLMODE" "$@"; }
export PGOPTIONS='-c default_transaction_read_only=on'
RESTORE_DB="inaivo_restore_test_${STAMP//-/_}"
log() { printf '%s\n' "$*" | tee -a "$OUT/evidence.txt"; }
log "backup started $STAMP"

srcpg psql -Atc "select 'server '||current_setting('server_version')" | tee -a "$OUT/evidence.txt" >/dev/null
SCHEMAS=(-n public); [ "$(srcpg psql -Atc "select count(*) from pg_namespace where nspname='supabase_migrations'")" = "1" ] && SCHEMAS+=(-n supabase_migrations)
log "schemas dumped: ${SCHEMAS[*]}"
srcpg pg_dump -Fc "${SCHEMAS[@]}" --no-owner -f "$OUT/inaivo_public.dump"
SIZE=$(wc -c < "$OUT/inaivo_public.dump" | tr -d ' '); SHA=$(shasum -a 256 "$OUT/inaivo_public.dump" | cut -d' ' -f1)
echo "$SHA  inaivo_public.dump" > "$OUT/inaivo_public.dump.sha256"
log "dump size bytes: $SIZE"; log "dump sha256: $SHA"
[ "$SIZE" -gt 10000 ] || { log "FAIL: dump suspiciously small"; exit 1; }
(cd "$OUT" && shasum -a 256 -c inaivo_public.dump.sha256 >/dev/null) && log "sha256 re-check: ok" || { log "FAIL: sha256 re-check"; exit 1; }
pg_restore --list "$OUT/inaivo_public.dump" > "$OUT/toc.txt" && log "archive table of contents readable: $(grep -c ' TABLE ' "$OUT/toc.txt") table definitions, $(grep -c 'TABLE DATA' "$OUT/toc.txt") data sections, $(grep -c ' FUNCTION ' "$OUT/toc.txt") functions, $(grep -c ' POLICY ' "$OUT/toc.txt") policies, $(grep -c ' TRIGGER ' "$OUT/toc.txt") triggers"
srcpg pg_dump -s "${SCHEMAS[@]}" --no-owner -f "$OUT/inaivo_schema_only.sql"; [ -s "$OUT/inaivo_schema_only.sql" ] && log "schema-only dump: $(wc -c < "$OUT/inaivo_schema_only.sql" | tr -d ' ') bytes, sha256 $(shasum -a 256 "$OUT/inaivo_schema_only.sql" | cut -d' ' -f1)" || { log "FAIL: schema-only dump empty"; exit 1; }
if [ "${SCHEMAS[*]}" != "-n public" ]; then srcpg psql -Atc "copy (select * from supabase_migrations.schema_migrations order by version) to stdout with csv header" > "$OUT/migration_ledger.csv"; log "migration ledger: $(srcpg psql -Atc "select count(*)||' entries, last: '||max(version)||' '||(array_agg(name order by version desc))[1] from supabase_migrations.schema_migrations")"; else log "migration ledger: supabase_migrations schema not present"; fi
srcpg psql -Atc "select 'database identity: db='||current_database()||' server='||current_setting('server_version')||' system_id='||(select system_identifier from pg_control_system())" | tee -a "$OUT/evidence.txt" >/dev/null || true
[ -z "${BACKUP_NOTE:-}" ] || log "context: $BACKUP_NOTE"
log "backup completed (UTC): $(date -u +%Y-%m-%dT%H:%M:%SZ)"

unset PGOPTIONS PGHOST PGPORT PGUSER PGPASSWORD PGDATABASE PGSERVICE PGSERVICEFILE PGPASSFILE PGSSLMODE
export PGHOST=localhost    # restore target is the LOCAL server only; the production credential is not in this shell
createdb "$RESTORE_DB"; trap 'echo "(scratch restore database kept: $RESTORE_DB -- it holds a copy of production data; remove it with: dropdb $RESTORE_DB)"' EXIT
for x in btree_gist pgcrypto uuid-ossp pg_trgm citext; do psql -d "$RESTORE_DB" -qc "create extension if not exists \"$x\"" >/dev/null 2>&1 || true; done   # extensions are not part of a -n public dump; constraints (gist exclusion) need them present
pg_restore --no-owner --no-privileges -d "$RESTORE_DB" "$OUT/inaivo_public.dump" 2> "$OUT/restore_stderr.txt" || true
BAD=$(grep "error:" "$OUT/restore_stderr.txt" | grep -vc "schema \"public\" already exists" || true)
log "restore errors other than the benign 'schema public already exists': $BAD (see restore_stderr.txt)"

COUNT_SQL="select string_agg(format('select %L as t, count(*) as n from %I.%I', case when table_schema='public' then table_name else table_schema||'.'||table_name end, table_schema, table_name), ' union all ' order by table_schema, table_name) from information_schema.tables where table_schema in ('public','supabase_migrations') and table_type='BASE TABLE'"
counts() { local q; q=$("$@" psql -Atc "$COUNT_SQL"); "$@" psql -At -F' ' -c "select * from ($q) x order by t"; }
PGOPTIONS='-c default_transaction_read_only=on' counts srcpg > "$OUT/rowcounts_source.txt"
PGDATABASE="$RESTORE_DB" counts env > "$OUT/rowcounts_restored.txt"
if [ "$BAD" = "0" ] && diff -q "$OUT/rowcounts_source.txt" "$OUT/rowcounts_restored.txt" >/dev/null; then
  log "ROW COUNTS: identical across $(wc -l < "$OUT/rowcounts_source.txt" | tr -d ' ') tables"; RESULT=PASS
else log "RESTORE ERRORS OR ROW COUNTS DIFFER:"; diff "$OUT/rowcounts_source.txt" "$OUT/rowcounts_restored.txt" | tee -a "$OUT/evidence.txt"; RESULT=FAIL; fi
for t in users customers invoices file_assets payments deliveries; do log "  $t: source=$(awk -v t=$t '$1==t{print $2}' "$OUT/rowcounts_source.txt") restored=$(awk -v t=$t '$1==t{print $2}' "$OUT/rowcounts_restored.txt")"; done
log "DATABASE BACKUP + RESTORE TEST: $RESULT"

if [ "${SKIP_STORAGE:-0}" != "1" ]; then
  read -rp "Supabase project URL (https://<ref>.supabase.co): " SBURL; read -rsp "Service role key (hidden): " SBKEY; echo
  SBURL="$SBURL" SBKEY="$SBKEY" OUTDIR="$OUT/storage" python3 -I "$ROOT/scripts/lib/storage_copy.py" | tee -a "$OUT/evidence.txt" || log "STORAGE COPY FAILED (the database backup above is unaffected; re-run only this step with scripts/storage_backup.sh $OUT)"
  unset SBKEY
  chmod -R go-rwx "$OUT"
fi
log "evidence: $OUT/evidence.txt"
[ "$RESULT" = PASS ]
