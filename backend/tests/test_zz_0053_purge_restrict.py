"""Migration 0053: the permanent-removal (purge_*) functions are executable by the OWNER login only.

Before 0053 any session running SQL as the runtime role could forge the application context (set_config('app.role','ADMIN'), set_config('app.user_id', <any uuid>)) and satisfy
require_admin(), because that check only compares two session settings. The function bodies then delete rows after switching off the append-only triggers. These tests prove:
the runtime role (with any context, real or forged), service_role, anon and authenticated cannot call them; the owner (break-glass) can, still needs the administrator context, and the
append-only trigger is back on afterwards; 0053 is idempotent and its rollback reopens exactly the pre-0053 privileges. Test database only; the 0024-0026 functions are created for the
module and dropped afterwards (they are not part of the test chain)."""
import os
import uuid

import pytest
from sqlalchemy.exc import DBAPIError

from tests.conftest import MIRROR, app_conn, osql, owner_ctx_conn, run

PROPOSED = os.path.join(os.path.dirname(__file__), "..", "alembic", "proposed")
FAKE = uuid.UUID("11111111-1111-1111-1111-111111111111")
CINV = "f9b0d6e0-e0d0-4931-9849-f6402414b74a"
AUDIT_IDS = ["0f1ea454-17ee-4590-9ef2-b238f848fbb9", "4a687286-8fb3-49ac-bd1d-9121e9137c9a", "96151f0b-c51e-4ad7-8c8e-0830a9a5902a", "a6f72e4b-9acb-456d-b4be-00006406a492"]
ACTIONS = ["invoices.insert", "invoices.update", "invoice.draft_created", "invoices.delete"]
FIVE = ["purge_catalogue_product", "purge_demo_account", "purge_demo_customer", "purge_demo_invoice_audit", "purge_inactive_product"]
CALLS = {
    "purge_catalogue_product": "select purge_catalogue_product('{a}', '{a}', 'TILO-LIME-200ML')",
    "purge_demo_account": "select purge_demo_account('{a}', '{a}', 20)",
    "purge_demo_customer": "select purge_demo_customer('{a}', '{a}')",
    "purge_demo_invoice_audit": "select purge_demo_invoice_audit('{a}')",
    "purge_inactive_product": "select purge_inactive_product('{a}', '{a}')",
}
GRANT_ALL = ("grant execute on function purge_catalogue_product(uuid, uuid, text), purge_demo_account(uuid, uuid, int), purge_demo_invoice_audit(uuid), "
             "purge_demo_customer(uuid, uuid), purge_inactive_product(uuid, uuid) to ")


def _sql(name):
    return open(os.path.join(PROPOSED, name), encoding="utf-8").read()


def _up():
    osql(_sql("0053_restrict_purge_functions.up.sql"))


def _down():
    osql(_sql("0053_restrict_purge_functions.down.sql"))


def _who_can(role):
    return sorted(r[0] for r in osql("select proname from pg_proc where proname like 'purge\\_%' and pronamespace = 'public'::regnamespace and has_function_privilege(:r, oid, 'execute')", r=role))


_FIVE_SCRIPTS = ("0020_purge_inactive_product.up.sql", "0023_purge_demo_customer.up.sql", "0024_purge_catalogue_product.up.sql", "0025_purge_demo_account.up.sql", "0026_purge_demo_invoice_audit.up.sql")


def _drop_five():
    """Drop whichever of the five purge functions exist (looked up by name, no CASCADE), so replaying their creation scripts is idempotent."""
    osql("do $$ declare f regprocedure; begin for f in select p.oid::regprocedure from pg_proc p where p.pronamespace = 'public'::regnamespace and p.proname in "
         "('purge_inactive_product', 'purge_demo_customer', 'purge_catalogue_product', 'purge_demo_account', 'purge_demo_invoice_audit') loop execute format('drop function %s', f); end loop; end $$")


@pytest.fixture(scope="module", autouse=True)
def all_five_functions():
    """Since 0055 the test chain no longer has the purge functions. Re-create all five for this module from their own historical scripts (with the grants those scripts make, plus the default
    privileges Supabase gives service_role/anon/authenticated), and retire them again afterwards with 0055."""
    _drop_five()   # the historical scripts use plain CREATE FUNCTION: start from a clean slate, whether or not the schema already has the functions (the production mirror does)
    for n in _FIVE_SCRIPTS:
        osql(_sql(n))
    osql(GRANT_ALL + "service_role, anon, authenticated")
    yield
    osql(_sql("0055_retire_purge_functions.up.sql"))
    if MIRROR:   # the production mirror still HAS the five functions (0055 is not applied there): put them back, closed to everyone but their owner (0053), so later modules see the mirror schema
        for n in _FIVE_SCRIPTS:
            osql(_sql(n))
        _up()


@pytest.fixture
def pre_0053():
    """The state production is in today: inaivo_app, service_role, anon and authenticated can all execute the purge functions."""
    osql(GRANT_ALL + "inaivo_app, service_role, anon, authenticated")
    yield
    _up()


@pytest.fixture
def audit_rows():
    """The four audit rows purge_demo_invoice_audit is allowed to remove, inserted by the owner (the table is append-only: this is how history is added, never removed)."""
    for i, a in zip(AUDIT_IDS, ACTIONS):
        osql("insert into audit_logs (id, action, entity_type, entity_id) values (:i, :a, 'invoices', :c) on conflict do nothing", i=i, a=a, c=CINV)
    yield


def _rows():
    return osql("select count(*) from audit_logs where id = any(cast(:i as uuid[]))", i=AUDIT_IDS)[0][0]


def test_runtime_role_service_role_anon_and_authenticated_have_no_execute_after_0053():
    _up()
    for role in ("inaivo_app", "service_role", "anon", "authenticated"):
        assert _who_can(role) == [], role
    assert _who_can("inaivo_owner") == FIVE
    assert osql("select count(*) from pg_proc p, aclexplode(p.proacl) a where p.proname like 'purge\\_%' and a.grantee = 0")[0][0] == 0   # nothing left for PUBLIC


def test_0053_closes_the_exposure_that_exists_before_it(pre_0053):
    assert _who_can("inaivo_app") == FIVE and _who_can("service_role") == FIVE     # the production starting point
    _up()
    assert _who_can("inaivo_app") == [] and _who_can("service_role") == []


def test_0053_is_idempotent_and_rollback_restores_the_old_privileges_exactly():
    _up()
    acl = osql("select proname, proacl::text from pg_proc where proname like 'purge\\_%' order by 1")
    _up()
    assert osql("select proname, proacl::text from pg_proc where proname like 'purge\\_%' order by 1") == acl
    _down()
    assert _who_can("inaivo_app") == FIVE and _who_can("service_role") == FIVE        # the rollback REOPENS the exposure
    assert _who_can("anon") == [] and _who_can("authenticated") == []                  # but never grants it to anon / authenticated
    _down()                                                                             # idempotent
    _up()
    assert _who_can("inaivo_app") == []


@pytest.mark.parametrize("fn", FIVE)
@pytest.mark.parametrize("ctx", ["none", "customer", "salesman", "office", "real_admin", "forged_admin_fake_id"])
def test_runtime_sessions_cannot_call_any_purge_function_whatever_context_they_set(world, fn, ctx):
    _up()
    uid = {"none": None, "customer": world.cust_user1, "salesman": world.salesman, "office": world.office, "real_admin": world.admin, "forged_admin_fake_id": FAKE}[ctx]
    role = {"none": None, "customer": "CUSTOMER", "salesman": "SALESMAN", "office": "OFFICE_STAFF", "real_admin": "ADMIN", "forged_admin_fake_id": "ADMIN"}[ctx]
    with pytest.raises(DBAPIError, match="permission denied for function"):
        with app_conn(user_id=uid, role=role, commit=True) as c:
            run(c, CALLS[fn].format(a=uid or world.admin))


def test_a_session_that_sets_its_own_settings_mid_transaction_is_still_refused(world, audit_rows):
    _up()
    with pytest.raises(DBAPIError, match="permission denied for function"):
        with app_conn(commit=True) as c:
            run(c, "select set_config('app.role', 'ADMIN', false), set_config('app.user_id', :u, false)", u=str(FAKE))
            run(c, "select purge_demo_invoice_audit(:u)", u=FAKE)
    assert _rows() == 4


def test_the_runtime_role_cannot_escalate_by_changing_role(world):
    _up()
    for stmt in ("set role inaivo_owner", "set role service_role", "set role postgres", "set session authorization inaivo_owner"):
        with pytest.raises(DBAPIError):
            with app_conn(commit=True) as c:
                run(c, stmt)


@pytest.mark.parametrize("role", ["service_role", "anon", "authenticated"])
def test_supabase_client_roles_are_refused_even_with_a_real_administrator_context(world, role):
    _up()
    try:
        with owner_ctx_conn(**world.admin_ctx(), commit=False) as c:
            run(c, f"set local role {role}")
            with pytest.raises(DBAPIError, match="permission denied for function"):
                run(c, "select purge_demo_invoice_audit(:a)", a=world.admin)
    except DBAPIError as e:                                                            # the owner login may not be allowed to SET ROLE to it; the privilege matrix above still proves it
        if "permission denied to set role" not in str(e):
            raise
        pytest.skip(f"owner cannot SET ROLE {role} in this cluster; covered by has_function_privilege")


def test_owner_break_glass_works_only_with_a_real_administrator_context_and_keeps_the_audit_trigger(world, audit_rows):
    _up()
    # the administrator check stays as a second factor: the owner with no context, or a non-admin context, is still refused
    with pytest.raises(DBAPIError, match="administrator approval required"):
        with owner_ctx_conn(commit=True) as c:
            run(c, "select purge_demo_invoice_audit(:a)", a=world.admin)
    with pytest.raises(DBAPIError, match="administrator approval required"):
        with owner_ctx_conn(user_id=world.office, role="OFFICE_STAFF", commit=True) as c:
            run(c, "select purge_demo_invoice_audit(:a)", a=world.office)
    with pytest.raises(DBAPIError, match="administrator approval required"):
        with owner_ctx_conn(user_id=world.admin, role="ADMIN", commit=True) as c:     # context of one admin, argument naming another user
            run(c, "select purge_demo_invoice_audit(:a)", a=world.office)
    assert _rows() == 4
    with owner_ctx_conn(**world.admin_ctx(), commit=True) as c:
        assert run(c, "select purge_demo_invoice_audit(:a)", a=world.admin)[0][0] == {"audit_logs": 4}
    assert _rows() == 0
    # the append-only protections are intact afterwards
    assert osql("select tgenabled from pg_trigger where tgname = 'trg_append_only' and tgrelid = 'audit_logs'::regclass")[0][0] == "O"
    aid = osql("insert into audit_logs (action, entity_type) values ('t.0053', 'test') returning id")[0][0]
    with pytest.raises(DBAPIError):
        osql("delete from audit_logs where id = :i", i=aid)
    with pytest.raises(DBAPIError):
        osql("update audit_logs set action = 'x' where id = :i", i=aid)


def test_before_0053_a_forged_context_deleted_append_only_rows(world, audit_rows, pre_0053):
    """The demonstration that justifies 0053 (kept so the exposure stays documented): a random uuid is accepted as the administrator."""
    assert osql("select count(*) from users where id = :u", u=FAKE)[0][0] == 0
    with app_conn(user_id=FAKE, role="ADMIN", commit=True) as c:
        assert run(c, "select purge_demo_invoice_audit(:u)", u=FAKE)[0][0] == {"audit_logs": 4}
    assert _rows() == 0


def test_0053_changes_no_function_body_and_no_data(world):
    q = "select proname, md5(prosrc) from pg_proc where proname like 'purge\\_%' or proname = 'require_admin' order by 1"
    before = osql(q)
    counts = osql("select (select count(*) from audit_logs), (select count(*) from products), (select count(*) from users)")[0]
    _up()
    assert osql(q) == before
    assert osql("select (select count(*) from audit_logs), (select count(*) from products), (select count(*) from users)")[0] == counts
