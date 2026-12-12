"""Migration 0051: the runtime role can no longer call app_setting(text, jsonb) directly. The settings table is staff-only under row-level security;
before 0051 a salesman or customer session could still read any value through the SECURITY DEFINER reader. Test database only."""
import os

import pytest
from sqlalchemy.exc import DBAPIError

from tests.conftest import app_conn, osql, run
from tests.test_phase2 import API, H

PROPOSED = os.path.join(os.path.dirname(__file__), "..", "alembic", "proposed")
SIG = "public.app_setting(text, jsonb)"
KEY = "reminders.quiet_start"


def _sql(name):
    return open(os.path.join(PROPOSED, name), encoding="utf-8").read()


def _up():
    osql(_sql("0051_revoke_app_setting_execute.up.sql"))


def _down():
    osql(_sql("0051_revoke_app_setting_execute.down.sql"))


def _can(role):
    return osql("select has_function_privilege(:r, cast(:s as regprocedure), 'execute')", r=role, s=SIG)[0][0]


@pytest.fixture
def restore_0051():
    yield
    osql("delete from app_settings where setting_key = :k", k=KEY)
    _up()


def _read(user, role):
    with app_conn(user_id=user, role=role) as c:
        return run(c, "select app_setting(:k, '\"none\"'::jsonb) #>> '{}'", k=KEY)[0][0]


def _table_rows(user, role):
    with app_conn(user_id=user, role=role) as c:
        return run(c, "select count(*) from app_settings where setting_key = :k", k=KEY)[0][0]


def test_only_the_runtime_role_and_outside_roles_lose_execute_the_owner_keeps_it():
    assert _can("inaivo_app") is False
    for role in ("anon", "authenticated"):
        if osql("select count(*) from pg_roles where rolname = :r", r=role)[0][0]:
            assert _can(role) is False, role
    assert osql("select has_function_privilege(current_user, cast(:s as regprocedure), 'execute')", s=SIG)[0][0] is True
    assert osql("select prosecdef from pg_proc where oid = cast(:s as regprocedure)", s=SIG)[0][0] is True        # DEFINER callers keep working


def test_settings_leaked_to_salesman_and_customer_sessions_before_0051_and_not_after(world, restore_0051):
    osql("insert into app_settings (setting_key, setting_value, updated_by) values (:k, '\"22:30\"'::jsonb, :a) on conflict (setting_key) do update set setting_value = excluded.setting_value", k=KEY, a=world.admin)
    for user, role in ((world.salesman, "SALESMAN"), (world.cust_user1, "CUSTOMER")):
        assert _table_rows(user, role) == 0                      # row-level security: the table shows them nothing
    _down()                                                      # the state before 0051
    assert _read(world.salesman, "SALESMAN") == "22:30" and _read(world.cust_user1, "CUSTOMER") == "22:30"       # LEAK through the function
    _up()
    for user, role in ((world.salesman, "SALESMAN"), (world.cust_user1, "CUSTOMER"), (world.office, "OFFICE_STAFF"), (world.admin, "ADMIN")):
        with pytest.raises(DBAPIError) as e:
            _read(user, role)
        assert "permission denied" in str(e.value).lower()


def test_staff_still_read_and_the_admin_still_changes_settings_through_the_api(client, world, restore_0051):
    assert client.get(f"{API}/settings", headers=H(client, world, "office")).status_code == 200
    assert client.get(f"{API}/settings", headers=H(client, world, "cust_user1")).status_code == 403
    assert client.get(f"{API}/settings", headers=H(client, world, "salesman")).status_code == 403
    r = client.put(f"{API}/settings", headers=H(client, world, "admin"), json={"values": {KEY: "22:30"}, "reason": "test"})
    assert r.status_code == 200, r.text
    assert osql("select app_setting(:k, 'null'::jsonb) #>> '{}'", k=KEY)[0][0] == "22:30"     # DEFINER callers (reminder runners, delivery_record) still read it as owner


def test_0051_is_idempotent_and_reversible(restore_0051):
    _up(); _up(); assert _can("inaivo_app") is False
    _down(); _down(); assert _can("inaivo_app") is True
    _up(); assert _can("inaivo_app") is False
    for name in ("0051_revoke_app_setting_execute.up.sql", "0051_revoke_app_setting_execute.down.sql"):
        s = _sql(name)
        assert "to_regprocedure" in s and "if f is null then return" in s
