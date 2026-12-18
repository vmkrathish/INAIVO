"""Security hardening: function privileges of migrations 0042-0047, 0048 (rls_auto_enable) and 0049 (RLS helper search_path). Test database only."""
import glob
import os
import re

import pytest
from sqlalchemy import create_engine, text

from tests.conftest import IDENTITY_MODE, OWNER_URL, app_conn, osql, run

PROPOSED = os.path.join(os.path.dirname(__file__), "..", "alembic", "proposed")
HELPERS = ["app_role()", "app_is_admin()", "app_is_staff()", "app_user_id()", "app_flag(text)"]


def _sql(name):
    return open(os.path.join(PROPOSED, name), encoding="utf-8").read()


def _created_and_revoked():
    """{migration: (function names it creates or replaces, names its explicit REVOKE block covers)}"""
    out = {}
    for f in sorted(glob.glob(os.path.join(PROPOSED, "004[2-7]_*.up.sql"))):
        s = open(f, encoding="utf-8").read()
        made = set(re.findall(r"(?i)create (?:or replace )?function\s+(\w+)", s))
        m = re.search(r"proname = any \(array\[(.*?)\]\)", s, re.S)
        out[os.path.basename(f)[:4]] = (made, set(re.findall(r"'(\w+)'", m.group(1))) if m else set())
    return out


def _roles():
    have = {r[0] for r in osql("select rolname from pg_roles where rolname in ('anon', 'authenticated', 'inaivo_app', 'service_role')")}
    return have


def test_every_function_a_migration_creates_is_in_its_own_revoke_block():
    """The gap found in the audit: 0044 created stop_reminders_on_delivery but its REVOKE list omitted it."""
    for mig, (made, revoked) in _created_and_revoked().items():
        assert made <= revoked, f"{mig}: created but not revoked: {sorted(made - revoked)}"
        assert revoked <= made | {"invoice_cancel", "invoice_share_document"}, f"{mig}: revokes names it does not create: {sorted(revoked - made)}"


def test_no_function_of_0042_to_0047_is_executable_by_public_anon_or_authenticated():
    names = sorted({n for made, _ in _created_and_revoked().values() for n in made} | {"invoice_cancel", "invoice_share_document"})
    rows = osql("select p.oid::regprocedure::text, p.proacl is null or exists (select 1 from aclexplode(p.proacl) a where a.grantee = 0) from pg_proc p "
                "where p.pronamespace = 'public'::regnamespace and p.proname = any(:n)", n=names)
    assert len(rows) >= 45
    assert [r[0] for r in rows if r[1]] == [], "PUBLIC may execute these"
    for role in sorted(_roles() & {"anon", "authenticated"}):
        bad = [r[0] for r in osql("select p.oid::regprocedure::text from pg_proc p where p.pronamespace = 'public'::regnamespace and p.proname = any(:n) "
                                  f"and has_function_privilege('{role}', p.oid, 'execute')", n=names)]
        assert bad == [], f"{role} may execute {bad}"


def test_the_runtime_role_keeps_exactly_the_grants_the_application_needs():
    must = ["payment_record(uuid,numeric,text,text,text,boolean)", "payment_verify(uuid)", "delivery_record(uuid,text,text,text,jsonb)", "delivery_review(uuid,text,text)",
            "delivery_assign(uuid)", "order_reminders_run(timestamp with time zone)", "delivery_reminders_run(timestamp with time zone)", "invoice_record_payment(uuid,numeric,text,text)"]
    for sig in must:
        assert osql("select has_function_privilege('inaivo_app', cast(:s as regprocedure), 'execute')", s=sig)[0][0], sig
    # trigger and internal helper functions are not executable by the runtime role
    for sig in ("payments_guard()", "delivery_event(uuid,text,text,text,uuid,text)", "payment_event(uuid,text,uuid,text)"):
        assert not osql("select has_function_privilege('inaivo_app', cast(:s as regprocedure), 'execute')", s=sig)[0][0], sig


# ---- 0048: rls_auto_enable() ------------------------------------------------------------------------------------------------------------------------------

@pytest.fixture
def fake_rls_auto_enable():
    """Supabase's function does not exist in a plain PostgreSQL database: create a look-alike with the production grants (EXECUTE to PUBLIC), remove it afterwards."""
    pre = osql("select to_regprocedure('public.rls_auto_enable()') is not null")[0][0]
    if not pre:
        osql("create function public.rls_auto_enable() returns event_trigger language plpgsql security definer set search_path to 'pg_catalog' as $$ begin null; end $$")
        osql("grant execute on function public.rls_auto_enable() to public")
    yield
    if not pre:
        osql("drop function public.rls_auto_enable()")


def _can(role, fn="public.rls_auto_enable()"):
    return osql("select has_function_privilege(:r, cast(:f as regprocedure), 'execute')", r=role, f=fn)[0][0]


def test_0048_closes_rls_auto_enable_to_public_anon_authenticated_and_the_runtime_role(fake_rls_auto_enable):
    roles = _roles() & {"anon", "authenticated", "inaivo_app"}
    assert "inaivo_app" in roles and _can("inaivo_app")                  # before: inherited from PUBLIC
    osql(_sql("0048_revoke_rls_auto_enable_execute.up.sql"))
    for r in roles:
        assert not _can(r), r
    assert osql("select not (p.proacl is null or exists (select 1 from aclexplode(p.proacl) a where a.grantee = 0)) from pg_proc p where p.oid = 'public.rls_auto_enable()'::regprocedure")[0][0]
    assert osql("select has_function_privilege(current_user, 'public.rls_auto_enable()'::regprocedure, 'execute')")[0][0]   # the owner keeps it
    osql(_sql("0048_revoke_rls_auto_enable_execute.up.sql"))             # idempotent
    osql(_sql("0048_revoke_rls_auto_enable_execute.down.sql"))           # reversible: back to what production had
    assert _can("inaivo_app") and osql("select p.proacl is null or exists (select 1 from aclexplode(p.proacl) a where a.grantee = 0) from pg_proc p where p.oid = 'public.rls_auto_enable()'::regprocedure")[0][0]
    osql(_sql("0048_revoke_rls_auto_enable_execute.up.sql"))             # leave it closed


def test_0048_touches_nothing_else_and_does_nothing_without_the_function():
    before = osql("select md5(string_agg(p.oid::regprocedure::text || coalesce(p.proacl::text, ''), ',' order by p.oid::regprocedure::text)) from pg_proc p where p.pronamespace = 'public'::regnamespace")[0][0]
    if osql("select to_regprocedure('public.rls_auto_enable()') is null")[0][0]:
        osql(_sql("0048_revoke_rls_auto_enable_execute.up.sql"))
        osql(_sql("0048_revoke_rls_auto_enable_execute.down.sql"))
    after = osql("select md5(string_agg(p.oid::regprocedure::text || coalesce(p.proacl::text, ''), ',' order by p.oid::regprocedure::text)) from pg_proc p where p.pronamespace = 'public'::regnamespace")[0][0]
    assert before == after


def test_0048_even_a_direct_call_is_refused_by_the_database(fake_rls_auto_enable):
    with pytest.raises(Exception, match="trigger functions can only be called as triggers"):
        osql("select public.rls_auto_enable()")


# ---- 0049: the five RLS helpers ----------------------------------------------------------------------------------------------------------------------------

def test_0049_pins_exactly_the_five_helpers_and_changes_nothing_else_about_them():
    rows = osql("select p.oid::regprocedure::text, p.proconfig, p.prosecdef, p.provolatile, pg_get_userbyid(p.proowner), p.prosrc from pg_proc p "
                "where p.pronamespace = 'public'::regnamespace and p.proname in ('app_role','app_is_admin','app_is_staff','app_user_id','app_flag')")
    assert len(rows) == 5
    for sig, cfg, definer, vol, owner, src in rows:
        assert cfg == ["search_path=public, pg_temp"], sig
        assert not definer and vol == "s", sig                     # still SECURITY INVOKER and STABLE, exactly as before
    src = {r[0]: r[5] for r in rows}["app_role()"]
    assert ("current_setting('app.role', true)" in src) if IDENTITY_MODE == "off" else ("identity_ctx()" in src)   # signed identity: the helper reads only the verified context


def test_0049_keeps_the_semantics_of_the_helpers(world):
    with app_conn(user_id=world.admin, role="ADMIN") as c:
        assert run(c, "select app_role(), app_is_admin(), app_is_staff(), app_user_id()::text")[0] == ("ADMIN", True, True, str(world.admin))
    with app_conn(user_id=world.office, role="OFFICE_STAFF") as c:
        assert run(c, "select app_role(), app_is_admin(), app_is_staff()")[0] == ("OFFICE_STAFF", False, True)
    with app_conn(user_id=world.salesman, role="SALESMAN") as c:
        assert run(c, "select app_is_admin(), app_is_staff()")[0] == (False, False)
    with app_conn() as c:       # no context at all: no role, no user, flags off
        assert run(c, "select app_role() is null, app_user_id() is null, app_is_staff() is not true, app_flag('worker')")[0] == (True, True, True, False)   # app_is_staff() is NULL without a role, exactly as before
    with app_conn(worker=True) as c:
        assert run(c, "select app_flag('worker')")[0][0] is True


def test_0049_a_caller_chosen_search_path_can_no_longer_redirect_the_helpers():
    """Before 0049 a session that can put its own schema in front of pg_catalog spoofs current_setting() and so every RLS policy; after it, it cannot.
    Everything runs in one transaction on the owner connection and is rolled back."""
    eng = create_engine(OWNER_URL)
    with eng.connect() as c:
        tx = c.begin()
        try:
            raw = lambda q: c.connection.cursor().execute(q)   # noqa: E731
            def role():
                cur = c.connection.cursor(); cur.execute("select app_role()"); return cur.fetchone()[0]
            raw("select set_config('app.role', 'CUSTOMER', true)")
            raw("create schema evil")
            raw("create function evil.current_setting(text, boolean) returns text language sql as $$ select 'ADMIN'::text $$")
            for h in HELPERS:
                raw(f"alter function public.{h} reset search_path")                      # the state production has today
            raw("set local search_path = evil, pg_catalog, public")
            if IDENTITY_MODE == "off":
                assert role() == "ADMIN", "unpinned helper was expected to be spoofable (this is the weakness 0049 closes)"
            else:
                assert role() != "ADMIN", "with signed identity even an UNPINNED helper cannot be redirected to a fake current_setting(): identity_ctx() pins its own search_path"
            raw("set local search_path = public")
            for h in HELPERS:
                raw(f"alter function public.{h} set search_path = public, pg_temp")      # what 0049 does
            raw("set local search_path = evil, pg_catalog, public")
            assert role() == ("CUSTOMER" if IDENTITY_MODE in ("off", "compat", "compat-unsigned") else None)
        finally:
            tx.rollback()


def test_0049_is_reversible_and_idempotent():
    def cfg():
        return osql("select count(*) from pg_proc where pronamespace = 'public'::regnamespace and proname in ('app_role','app_is_admin','app_is_staff','app_user_id','app_flag') "
                    "and proconfig::text like '%search_path=public, pg_temp%'")[0][0]
    assert cfg() == 5
    osql(_sql("0049_pin_rls_helper_search_path.up.sql")); assert cfg() == 5      # idempotent
    osql(_sql("0049_pin_rls_helper_search_path.down.sql")); assert cfg() == 0
    osql(_sql("0049_pin_rls_helper_search_path.up.sql")); assert cfg() == 5
