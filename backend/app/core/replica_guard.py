"""Refusal rules for the local production-data replica workflow (scripts/replica_build.py, scripts/run_local_api.sh).

Anything that builds, loads or writes test data into a replica must pass its database URL through `assert_local_replica_url` first.
The check is deliberately a whitelist, not a blacklist: only a local PostgreSQL server (loopback host or a unix socket) and a database
whose name starts with `inaivo_replica` are accepted, and anything that looks like the hosted project is refused outright.
It does not read any secret and never prints a password: error messages carry only the host and database name."""
from __future__ import annotations

from urllib.parse import unquote, urlsplit

LOCAL_HOSTS = {"localhost", "127.0.0.1", "::1", ""}      # "" = unix socket / default local connection
REPLICA_DB_PREFIX = "inaivo_replica"
# Markers of the hosted environments. Matched against the whole URL (lower-cased) so a renamed host or a pooler user name is still caught.
HOSTED_MARKERS = ("supabase", "pooler", "onrender", "render.com", "amazonaws", "neon.tech", "vercel", "kkelgkxcabujmqmqhxta")
PRODUCTION_ROLES = {"postgres", "service_role", "supabase_admin", "authenticator"}


class ReplicaGuardError(RuntimeError):
    """The URL (or environment) is not a disposable local replica. Nothing was connected to."""


def _parts(url: str):
    u = url.strip()
    for prefix in ("postgresql+psycopg://", "postgresql+psycopg2://", "postgres://"):
        if u.startswith(prefix):
            u = "postgresql://" + u[len(prefix):]
    p = urlsplit(u)
    if p.scheme != "postgresql":
        raise ReplicaGuardError("not a PostgreSQL URL")
    return p


def assert_local_replica_url(url: str, *, db_prefix: str = REPLICA_DB_PREFIX) -> None:
    """Raise ReplicaGuardError unless `url` points at a local database named `<db_prefix>*` with a local-only role."""
    if not url or not url.strip():
        raise ReplicaGuardError("no database URL given")
    low = url.lower()
    for marker in HOSTED_MARKERS:
        if marker in low:
            raise ReplicaGuardError("refused: the URL looks like a hosted environment (production), not a local replica")
    p = _parts(url)
    host = (p.hostname or "").lower()
    if host not in LOCAL_HOSTS:
        raise ReplicaGuardError(f"refused: host {host!r} is not local (only localhost / 127.0.0.1 / ::1 / a unix socket)")
    user = unquote(p.username or "")
    if "." in user or user.lower() in PRODUCTION_ROLES:
        raise ReplicaGuardError("refused: the database role looks like a hosted-project role, not a local-only one")
    db = unquote((p.path or "").lstrip("/"))
    if not db.startswith(db_prefix):
        raise ReplicaGuardError(f"refused: database {db!r} is not a replica database (its name must start with {db_prefix!r})")


def assert_replica_environment(env: dict, *, urls: list[str]) -> None:
    """Environment gate for a replica run: not production, and every URL passes `assert_local_replica_url`."""
    if str(env.get("ENV", "")).lower() == "production":
        raise ReplicaGuardError("refused: ENV=production")
    for u in urls:
        assert_local_replica_url(u)
