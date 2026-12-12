#!/usr/bin/env python3
"""Validate a PostgreSQL connection URI read from STDIN and print shell-safe SRC_PG* assignments on STDOUT.

Secrets never appear in argv, stdout diagnostics or stderr: errors name only WHICH check failed (never the value).
Exit status: 0 = valid, 2 = rejected (reason on stderr). Nothing is printed to stdout unless every check passed.
PG_URI_ALLOW_LOCAL=1 permits a localhost host (tests only); otherwise a local host is refused so a local DB is never silently used as "production".
"""
import os
import re
import shlex
import sys
import urllib.parse as u


def reject(msg):
    sys.stderr.write("REJECTED: " + msg + "\n")
    sys.exit(2)


def main():
    raw = sys.stdin.read()
    # terminals can add bracketed-paste markers (ESC[200~ ... ESC[201~) and stray control characters: remove them, then trim whitespace/quotes
    raw = re.sub(r"\x1b\[[0-9;]*[~A-Za-z]", "", raw)
    raw = re.sub(r"[\x00-\x1f\x7f]", "", raw).strip().strip("'\"")
    if not raw:
        reject("nothing was entered (empty input).")
    low = raw.lower()
    if low.startswith(("psql ", "pg_dump ")):
        reject("this looks like a command line; enter only the URI that starts with postgresql://")
    if low.startswith(("http://", "https://")):
        reject("this is a web URL, not a database connection string; use Supabase > Connect > Session pooler (or Direct) URI.")
    if not low.startswith(("postgresql://", "postgres://")):
        reject("the value does not start with postgresql:// (scheme missing or unsupported).")
    if "[your-password]" in low or "[password]" in low or "<password>" in low:
        reject("the password placeholder is still in the string; replace it with the real database password (percent-encode special characters).")
    try:
        r = u.urlsplit(raw)
        host, port = r.hostname, r.port
    except ValueError:
        reject("the URI cannot be parsed (unmatched [ ] or a non-numeric/out-of-range port). A password containing @ / ? # : % [ ] must be percent-encoded.")
    if not host:
        reject("hostname is missing. If the password contains @ / ? # it must be percent-encoded (@=%40 /=%2F ?=%3F #=%23).")
    if host in ("localhost", "127.0.0.1", "::1", "0.0.0.0") and os.environ.get("PG_URI_ALLOW_LOCAL") != "1":
        reject("the host is this computer; production is a remote Supabase host. A local database is never substituted.")
    user = u.unquote(r.username or "")
    if not user:
        reject("username is missing (Supabase pooler users look like postgres.<project-ref>).")
    pw = u.unquote(r.password or "")
    if not pw:
        reject("password is missing.")
    db = u.unquote((r.path or "").lstrip("/"))
    if not db:
        reject("database name is missing (the path after the port, normally /postgres).")
    if "/" in db:
        reject("database name contains '/'; a password containing / must be percent-encoded.")
    port = port or 5432
    if port == 6543:
        reject("port 6543 is the Supabase TRANSACTION pooler; pg_dump needs the SESSION pooler or the direct connection (port 5432).")
    q = dict(u.parse_qsl(r.query))
    ssl = q.get("sslmode") or ("prefer" if os.environ.get("PG_URI_ALLOW_LOCAL") == "1" else "require")
    if ssl not in ("disable", "allow", "prefer", "require", "verify-ca", "verify-full"):
        reject("sslmode is not a valid libpq value.")
    for k, v in (("SRC_PGHOST", host), ("SRC_PGPORT", str(port)), ("SRC_PGUSER", user), ("SRC_PGPASSWORD", pw), ("SRC_PGDATABASE", db), ("SRC_PGSSLMODE", ssl)):
        print("%s=%s" % (k, shlex.quote(v)))


if __name__ == "__main__":
    main()
