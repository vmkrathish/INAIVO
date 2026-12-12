#!/usr/bin/env bash
# Re-run ONLY the Supabase Storage copy for an existing database backup (no pg_dump, no new backup folder).
#   Run in YOUR terminal:   scripts/storage_backup.sh [build/backups/<timestamp>]     (default: the newest backup folder)
# Asks for the project URL and the service-role key (hidden input; never echoed, logged or written). Read-only against Supabase.
# Objects land in <backup>/storage/ with manifest.json (sha256 per object); a line is appended to <backup>/evidence.txt.
set -euo pipefail
ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
OUT="${1:-}"
[ -n "$OUT" ] || OUT="$(ls -1d "$ROOT"/build/backups/*/ 2>/dev/null | sort | tail -1)"
OUT="${OUT%/}"; case "$OUT" in /*) ;; *) OUT="$ROOT/$OUT";; esac
case "$OUT" in "$ROOT"/build/backups/*) ;; *) echo "ABORT: backup folder must be inside $ROOT/build/backups"; exit 1;; esac
[ -f "$OUT/evidence.txt" ] || { echo "ABORT: $OUT has no evidence.txt (not a backup folder)"; exit 1; }
grep -q "DATABASE BACKUP + RESTORE TEST: PASS" "$OUT/evidence.txt" || { echo "ABORT: that backup's database test is not PASS"; exit 1; }
[ ! -e "$OUT/storage/manifest.json" ] || { echo "ABORT: $OUT/storage/manifest.json already exists; move it aside first (nothing is overwritten)"; exit 1; }
read -rp "Supabase project URL (https://<ref>.supabase.co): " SBURL
read -rsp "Service role key (hidden): " SBKEY; echo
umask 077
SBURL="$SBURL" SBKEY="$SBKEY" OUTDIR="$OUT/storage" python3 -I "$ROOT/scripts/lib/storage_copy.py" | tee -a "$OUT/evidence.txt"
unset SBKEY
chmod -R go-rwx "$OUT"
echo "evidence: $OUT/evidence.txt"
