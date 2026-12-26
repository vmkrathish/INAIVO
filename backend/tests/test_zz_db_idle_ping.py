"""The check made on a database connection that sat idle: one round trip (autocommit), and it must leave the connection as it found it."""
import pytest
from sqlalchemy import exc

from app.core import db as dbm


class _Cursor:
    def __init__(self, conn): self.conn = conn
    def execute(self, sql):
        if self.conn.dead:
            raise OSError("closed by the pooler")
        self.conn.ran.append((sql, self.conn.autocommit))
    def close(self): pass


class _Conn:
    def __init__(self, dead=False): self.autocommit, self.dead, self.ran = False, dead, []
    def cursor(self): return _Cursor(self)


class _Record:
    def __init__(self): self.info = {}


def test_an_idle_connection_is_checked_outside_a_transaction_and_restored():
    conn = _Conn()
    dbm._ping_when_idle(conn, _Record(), None)
    assert conn.ran == [("select 1", True)] and conn.autocommit is False


def test_a_dead_connection_is_replaced():
    with pytest.raises(exc.DisconnectionError):
        dbm._ping_when_idle(_Conn(dead=True), _Record(), None)
