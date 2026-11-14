"""Database access. Every transaction starts by setting transaction-local settings that PostgreSQL row-level security
policies read (app.user_id, app.role, ...). They come from the verified server-side identity, never from client input."""
from collections.abc import Iterator

from sqlalchemy import create_engine, event
from sqlalchemy.orm import Session, sessionmaker

from app.core.config import get_settings
from app.core.context import client_ip_var, request_id_var

_engine = None
_factory: sessionmaker[Session] | None = None


def engine():
    global _engine
    if _engine is None:
        s = get_settings()
        _engine = create_engine(
            s.database_url, pool_size=s.db_pool_size, max_overflow=s.db_max_overflow, pool_timeout=s.db_pool_timeout,
            pool_pre_ping=True, pool_recycle=1800,
            # prepare_threshold=None: safe behind Supabase's transaction-mode pooler (no server-side prepared statements)
            connect_args={"connect_timeout": s.db_connect_timeout, "prepare_threshold": None},
        )
    return _engine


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


@event.listens_for(Session, "after_begin")
def _apply_context(session: Session, transaction, connection) -> None:  # noqa: ANN001
    i = session.info
    connection.exec_driver_sql(
        "select set_config('app.user_id', %s, true), set_config('app.role', %s, true), set_config('app.auth', %s, true),"
        " set_config('app.worker', %s, true), set_config('app.request_id', %s, true), set_config('app.client_ip', %s, true),"
        " set_config('statement_timeout', %s, true)",
        (str(i.get("user_id") or ""), str(i.get("role") or ""), "on" if i.get("auth") else "", "on" if i.get("worker") else "",
         request_id_var.get() or "", client_ip_var.get() or "", str(get_settings().db_statement_timeout_ms)),
    )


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
