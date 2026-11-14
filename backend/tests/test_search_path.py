"""search_path hardening (proposed migration 0007). Every test states what it proves on 0006 and on 0007:
run `pytest` for the live state and `INAIVO_TEST_PROPOSED=1 pytest` for the state after 0007."""
import pytest
from sqlalchemy.exc import DBAPIError

from tests.conftest import PROPOSED, app_conn, osql, run
from tests.test_invariants import admin, make_invoice, new_order

E = DBAPIError
HELPERS = {"app_user_id", "app_role", "app_flag", "app_is_staff", "app_is_admin"}


def test_which_functions_have_a_fixed_search_path():
    rows = osql("select p.proname, exists (select 1 from unnest(coalesce(p.proconfig, '{}')) c where c like 'search_path=%'), p.prosecdef from pg_proc p "
                "where p.pronamespace = 'public'::regnamespace and p.proname <> 'rls_auto_enable' "
                "and not exists (select 1 from pg_depend d where d.objid = p.oid and d.deptype = 'e')")
    unpinned = {r[0] for r in rows if not r[1]}
    assert not [r[0] for r in rows if r[2] and not r[1]], "every SECURITY DEFINER function must be pinned"
    if PROPOSED:
        assert unpinned == HELPERS  # the five inlinable RLS helpers, on purpose (see the migration comment)
    else:
        assert len(unpinned) == 26 and HELPERS < unpinned  # the 26 reported by Supabase's advisor


def test_a_temp_table_cannot_shadow_the_status_rules(world):
    """The runtime role may create temporary tables (TEMPORARY is inherited from PUBLIC) and pg_temp is searched first for tables."""
    with app_conn(**admin(world)) as c:
        o = new_order(c, world)
        run(c, "create temp table status_transitions (like public.status_transitions)")
        run(c, "insert into status_transitions values ('order', 'SUBMITTED', 'DELIVERED')")  # a rule the real table does not contain
        if PROPOSED:
            with pytest.raises(E, match="illegal order status"):
                run(c, "update orders set status = 'DELIVERED' where id = :o", o=o)
        else:
            assert run(c, "update orders set status = 'DELIVERED' where id = :o returning status", o=o)[0][0] == "DELIVERED"  # the bypass 0006 closes


def test_a_temp_table_cannot_shadow_invoice_immutability(world):
    with app_conn(**admin(world)) as c:
        inv, ver = make_invoice(c, world)
        run(c, "insert into invoice_acknowledgements (invoice_version_id, customer_id, action) values (:v, :c, 'ACCEPTED')", v=ver, c=world.cust1)
        run(c, "create temp table invoice_acknowledgements (like public.invoice_acknowledgements)")  # an empty look-alike: "nothing was accepted"
        sql = "update invoice_versions set subtotal = 1, grand_total = 1 where id = :v returning subtotal"
        if PROPOSED:
            with pytest.raises(E, match="immutable"):
                run(c, sql, v=ver)
        else:
            assert float(run(c, sql, v=ver)[0][0]) == 1.0  # an acknowledged invoice rewritten: the bypass 0006 closes


def test_the_runtime_role_cannot_run_ddl_or_change_its_own_rights(world):
    for sql in ("create table public.zz_probe (i int)", "create schema zz_probe", "alter table public.users add column zz int", "drop table public.users",
                "create function public.zz() returns int language sql as 'select 1'", "create role zz_probe", "alter role inaivo_app createdb",
                "truncate public.users", "select 1 from public.alembic_version", "grant select on table public.alembic_version to public"):
        with app_conn(**admin(world)) as c:
            with pytest.raises(E):
                run(c, sql)
    with app_conn(**admin(world)) as c:  # PostgreSQL only warns when a non-owner runs GRANT; what matters is that nothing was granted
        run(c, "grant all on table public.users to public")
        assert run(c, "select has_table_privilege('public', 'public.users', 'select'), has_table_privilege('public', 'public.alembic_version', 'select')")[0] == (False, False)
