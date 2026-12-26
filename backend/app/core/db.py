"""Database access. Every transaction starts by setting transaction-local settings that PostgreSQL row-level security
policies read (app.user_id, app.role, ...). They come from the verified server-side identity, never from client input."""
import logging
import os
import time
from collections.abc import Iterator
from urllib.parse import urlsplit

from sqlalchemy import create_engine, event, exc
from sqlalchemy.orm import Session, sessionmaker

from app.core.config import get_settings
from app.core.context import client_ip_var, request_id_var
from app.security import identity

_engine = None
_factory: sessionmaker[Session] | None = None


def refuse_unintended_remote_database(env: str, database_url: str) -> None:
    """A development or test process must never open the hosted database by accident (for example a bare `uvicorn` in backend/ that reads a .env holding the
    production URL). Allowed: ENV=production, any process on Render (Render always sets RENDER), a local database, or an explicit INAIVO_ALLOW_REMOTE_DB=1.
    The message names the host only; it never contains the user, password or full URL."""
    if env == "production" or os.environ.get("RENDER") or os.environ.get("INAIVO_ALLOW_REMOTE_DB") == "1":
        return
    host = (urlsplit(database_url.replace("postgresql+psycopg://", "postgresql://")).hostname or "").lower()
    if host in ("", "localhost", "127.0.0.1", "::1") or host.endswith(".localhost"):
        return
    raise RuntimeError(f"refused: ENV={env} would connect to a remote database ({host}). Use a disposable local database for development and tests, or set INAIVO_ALLOW_REMOTE_DB=1 on purpose.")


def engine():
    global _engine
    if _engine is None:
        s = get_settings()
        refuse_unintended_remote_database(s.env, s.database_url)
        _engine = create_engine(
            s.database_url, pool_size=s.db_pool_size, max_overflow=s.db_max_overflow, pool_timeout=s.db_pool_timeout,
            pool_pre_ping=False, pool_recycle=1800,   # a connection is checked with 'select 1' only after it sat idle (see _ping_when_idle): that check cost one 170 ms round trip on every request
            # prepare_threshold=None: safe behind Supabase's transaction-mode pooler (no server-side prepared statements)
            connect_args={"connect_timeout": s.db_connect_timeout, "prepare_threshold": None},
        )
        event.listen(_engine, "do_connect", _timed_connect)
        event.listen(_engine, "checkin", lambda dbapi, rec: rec.info.__setitem__("last_used", time.monotonic()))
        event.listen(_engine, "checkout", _ping_when_idle)
    return _engine


IDLE_PING_SECONDS = 20


def _timed_connect(dialect, record, cargs, cparams):  # noqa: ANN001
    """Opens the connection as usual and logs how long it took (a duration only: never the address or credentials)."""
    started = time.perf_counter()
    connection = dialect.connect(*cargs, **cparams)
    logging.getLogger("inaivo.db").info("db connect", extra={"fields": {"connect_ms": round((time.perf_counter() - started) * 1000, 1)}})
    return connection


def _ping_when_idle(dbapi_connection, record, proxy) -> None:  # noqa: ANN001
    """A pooled connection used a moment ago is trusted; one that sat idle is checked first, so a connection the pooler closed never fails a request."""
    if time.monotonic() - record.info.get("last_used", 0) < IDLE_PING_SECONDS:
        return
    try:
        dbapi_connection.autocommit = True   # the check is then ONE round trip; inside a transaction it is three (BEGIN, select, ROLLBACK)
        cur = dbapi_connection.cursor()
        cur.execute("select 1")
        cur.close()
        dbapi_connection.autocommit = False
    except Exception as e:  # noqa: BLE001
        raise exc.DisconnectionError() from e   # the connection is thrown away, so its autocommit setting goes with it


def session_factory() -> sessionmaker[Session]:
    global _factory
    if _factory is None:
        _factory = sessionmaker(engine(), expire_on_commit=False, autoflush=False)
    return _factory


def reset_engine() -> None:
    global _engine, _factory
    if _engine is not None:
        _engine.dispose()
    _engine, _factory = None, None


_signing: tuple | None = None   # (settings id, SigningKey | None)


def _signing_key():
    global _signing
    st = get_settings()
    if _signing is None or _signing[0] is not st:
        k = st.identity_signing_key
        _signing = (st, identity.parse_key(k.get_secret_value(), st.identity_key_id, st.identity_ttl_seconds) if k else None)
    return _signing[1]


@event.listens_for(Session, "after_begin")
def _apply_context(session: Session, transaction, connection) -> None:  # noqa: ANN001
    """One identity per transaction. With a signing key: the signed app.ctx only (the old settings are NOT sent, so nothing depends on them). Without one: the old
    settings, honoured by the database only while ID2 is not applied."""
    i = session.info
    st = get_settings()
    key = _signing_key()
    common = (request_id_var.get() or "", client_ip_var.get() or "", str(st.db_statement_timeout_ms))
    if key is None:
        connection.exec_driver_sql(
            "select set_config('app.user_id', %s, true), set_config('app.role', %s, true), set_config('app.auth', %s, true),"
            " set_config('app.worker', %s, true), set_config('app.request_id', %s, true), set_config('app.client_ip', %s, true),"
            " set_config('statement_timeout', %s, true)",
            (str(i.get("user_id") or ""), str(i.get("role") or ""), "on" if i.get("auth") else "", "on" if i.get("worker") else "", *common),
        )
        return
    ctx = identity.issue(key, user_id=i.get("user_id"), role=i.get("role"), auth=bool(i.get("auth")), worker=bool(i.get("worker")))
    # one statement, one round trip: set the context AND claim its nonce for this transaction (a replay in another transaction is then refused)
    connection.exec_driver_sql(
        "select set_config('app.ctx', %s, true), identity_claim(%s), set_config('app.request_id', %s, true), set_config('app.client_ip', %s, true), set_config('statement_timeout', %s, true)",
        (ctx, ctx, *common),
    )


def apply_context(db: Session, *, user_id=None, role=None, auth=False, worker=False) -> None:
    """Change the RLS context inside the current transaction (one round trip), for callers that continue reading in the same transaction."""
    began = db.in_transaction()
    db.info.update(user_id=user_id, role=role, auth=auth, worker=worker)
    conn = db.connection()          # starting the transaction applies the context itself (after_begin)
    if began:
        _apply_context(db, None, conn)


def set_context(db: Session, *, user_id=None, role=None, auth=False, worker=False) -> None:
    """Change the RLS context. Ends the current transaction so the new context applies to the next one."""
    if db.in_transaction():
        db.commit()
    db.info.update(user_id=user_id, role=role, auth=auth, worker=worker)


def get_db() -> Iterator[Session]:
    db = session_factory()()
    try:
        yield db
    finally:
        db.close()
