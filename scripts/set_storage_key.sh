#!/bin/bash
# Adds SUPABASE_SERVICE_ROLE_KEY to backend/.env (a git-ignored file) so the LOCAL backend can make links to the private logo and product pictures,
# the way the Render backend already does. You type the key; it is hidden, never printed, never put on a command line, and never sent anywhere.
# Where to find it: Supabase dashboard > Project Settings > API keys > the SECRET / service_role key (not the publishable / anon key).
# It is a server-side secret: it goes in backend/.env only, never in the Flutter app or in Git.
#   usage: scripts/set_storage_key.sh             add the key (does nothing if a usable one is already there)
#          scripts/set_storage_key.sh --replace   replace the key that is there (for example after rotating it)
# Safety: it refuses to run with shell tracing on (a trace would print the key), refuses if backend/.env is not git-ignored, never hides a read error,
# keeps every other line of backend/.env exactly as it is, and leaves the file readable by you only (600).

# 1. Tracing prints every command with its values, including the key. Refuse if it is on (bash -x, or SHELLOPTS=xtrace in the environment), and make sure it stays off.
case "$-" in *x*) echo "Shell tracing is on (bash -x or SHELLOPTS=xtrace); it would print the key. Turn it off and run this again. Nothing was changed." >&2; exit 1;; esac
set +x
set -euo pipefail
umask 077                                                   # anything created below is readable by you only

MODE="add"
case "${1:-}" in "") ;; --replace) MODE="replace";; *) echo "usage: scripts/set_storage_key.sh [--replace]" >&2; exit 2;; esac

REPO="$(cd "$(dirname "$0")/.." && pwd)"; ENVF="$REPO/backend/.env"
NAME_RE='^[[:space:]]*(export[[:space:]]+)?SUPABASE_SERVICE_ROLE_KEY[[:space:]]*='                        # any line that sets the variable, empty or not
VALUE_RE="${NAME_RE}[[:space:]]*(\"[^\"]+\"|'[^']+'|[^\"'[:space:]#]+)"                                    # one that sets it to something

TMP=""; KEY=""
cleanup() { [ -z "$TMP" ] || rm -f "$TMP"; KEY=""; }
trap cleanup EXIT
trap 'echo; echo "Cancelled; nothing was changed." >&2; exit 130' INT TERM HUP

fail() { echo "$1 Nothing was changed." >&2; exit 1; }
# grep answers 0 (found), 1 (not found) or 2+ (it could not read the file). Only 0 and 1 are answers; anything else stops here.
count() { local n rc=0; n="$(grep -cE "$1" "$2")" || rc=$?; [ "$rc" -le 1 ] || fail "Could not read $2 (grep status $rc)."; printf '%s' "$n"; }

[ -f "$ENVF" ] || fail "backend/.env not found."
[ -r "$ENVF" ] && [ -w "$ENVF" ] || fail "backend/.env cannot be read and written by this user."
git -C "$REPO" check-ignore -q backend/.env || fail "backend/.env is not git-ignored; refusing to put a secret in it."
if git -C "$REPO" ls-files --error-unmatch backend/.env >/dev/null 2>&1; then fail "backend/.env is tracked by Git; refusing to put a secret in it."; fi

HAS="$(count "$VALUE_RE" "$ENVF")"
if [ "$HAS" -gt 0 ] && [ "$MODE" = "add" ]; then echo "SUPABASE_SERVICE_ROLE_KEY is already set in backend/.env; nothing changed. (Use --replace to change it.)"; exit 0; fi

printf 'Paste the Supabase secret / service_role key (nothing will be shown): '; IFS= read -rs KEY || true; echo
KEY="$(printf '%s' "$KEY" | tr -d '[:space:]')"
[ "${#KEY}" -ge 30 ] || fail "That is too short to be a key."
case "$KEY" in eyJ*|sb_secret_*) ;; *) fail "That does not look like a Supabase secret key (it should start with eyJ or sb_secret_).";; esac

TOTAL="$(count '' "$ENVF")"; KEYLINES="$(count "$NAME_RE" "$ENVF")"
TMP="$(mktemp "$ENVF.XXXXXX")"; chmod 600 "$TMP"
rc=0; grep -vE "$NAME_RE" "$ENVF" > "$TMP" || rc=$?
[ "$rc" -le 1 ] || fail "Could not read backend/.env (grep status $rc)."
printf 'SUPABASE_SERVICE_ROLE_KEY=%s\n' "$KEY" >> "$TMP"
# Before replacing the file: it must hold every other line it had, plus the one key line.
[ "$(count '' "$TMP")" -eq $((TOTAL - KEYLINES + 1)) ] || fail "The new file did not match the old one."
mv "$TMP" "$ENVF"; TMP=""; chmod 600 "$ENVF"
echo "Saved to backend/.env (value not shown). Now restart the backend: ./scripts/run_deployed_backend.sh  (readiness will then say \"storage\":\"configured\")."
