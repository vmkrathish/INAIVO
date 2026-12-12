"""Migration 0055: the five purge functions are retired (owner decision, Phase 9). Disposable test database only.

Covers: absence after the chain (fresh install), upgrade from the pre-0055 baseline (functions present with the production grants), a second run, no data touched, runtime-role denial, the no-op
rollback that never recreates a function or a grant, a dependent object stopping the drop (no CASCADE), and that no application code path or CLI command can reach a purge function any more."""
import importlib
import os
import pathlib
import uuid

import pytest
from sqlalchemy.exc import DBAPIError

from tests.conftest import app_conn, osql, owner_ctx_conn, run

PROPOSED = os.path.join(os.path.dirname(__file__), "..", "alembic", "proposed")
APP = pathlib.Path(__file__).resolve().parents[1] / "app"
FIVE = ["purge_catalogue_product", "purge_demo_account", "purge_demo_customer", "purge_demo_invoice_audit", "purge_inactive_product"]
HISTORY = ["0020_purge_inactive_product.up.sql", "0023_purge_demo_customer.up.sql", "0024_purge_catalogue_product.up.sql", "0025_purge_demo_account.up.sql", "0026_purge_demo_invoice_audit.up.sql"]
GRANT_PROD = ("grant execute on function purge_catalogue_product(uuid, uuid, text), purge_demo_account(uuid, uuid, int), purge_demo_invoice_audit(uuid), "
              "purge_demo_customer(uuid, uuid), purge_inactive_product(uuid, uuid) to inaivo_app, service_role")


def _sql(n):
    return open(os.path.join(PROPOSED, n), encoding="utf-8").read()


def _present():
    return [r[0] for r in osql("select proname from pg_proc where pronamespace = 'public'::regnamespace and proname like 'purge\\_%' order by 1")]


def _baseline():
    """What production looks like today: all five exist, executable by the runtime role and service_role."""
    for n in HISTORY:
        osql(_sql(n))
    osql(GRANT_PROD)


@pytest.fixture(autouse=True)
def retired_again():
    yield
    osql(_sql("0055_retire_purge_functions.up.sql"))


def test_fresh_install_chain_ends_with_no_purge_function(world):
    osql(_sql("0055_retire_purge_functions.up.sql"))
    assert _present() == []


def test_upgrade_from_the_production_baseline_drops_exactly_the_five_and_deletes_no_data(world):
    _baseline()
    assert _present() == FIVE
    assert osql("select count(*) from pg_proc p, aclexplode(p.proacl) a where p.proname like 'purge\\_%' and a.grantee = (select oid from pg_roles where rolname = 'inaivo_app')")[0][0] == 5   # the exposure being closed
    before = {t: osql(f"select count(*) from {t}")[0][0] for t in ("audit_logs", "products", "users", "customers", "stock_movements", "product_prices", "invoices")}
    functions_before = osql("select count(*) from pg_proc where pronamespace = 'public'::regnamespace")[0][0]
    osql(_sql("0055_retire_purge_functions.up.sql"))
    assert _present() == []
    assert osql("select count(*) from pg_proc where pronamespace = 'public'::regnamespace")[0][0] == functions_before - 5      # only those five
    assert {t: osql(f"select count(*) from {t}")[0][0] for t in before} == before                                              # not a row removed
    # the append-only protections are untouched
    assert osql("select tgenabled from pg_trigger where tgname = 'trg_append_only' and tgrelid = 'audit_logs'::regclass")[0][0] == "O"


def test_running_it_twice_is_harmless(world):
    _baseline()
    osql(_sql("0055_retire_purge_functions.up.sql"))
    osql(_sql("0055_retire_purge_functions.up.sql"))
    assert _present() == []


@pytest.mark.parametrize("ctx", ["none", "customer", "forged_admin", "real_admin"])
def test_the_runtime_role_cannot_call_a_purge_function_with_any_context(world, ctx):
    uid = {"none": None, "customer": world.cust_user1, "forged_admin": uuid.UUID(int=7), "real_admin": world.admin}[ctx]
    role = {"none": None, "customer": "CUSTOMER", "forged_admin": "ADMIN", "real_admin": "ADMIN"}[ctx]
    for fn, args in (("purge_inactive_product", "(:a, :a)"), ("purge_demo_customer", "(:a, :a)"), ("purge_catalogue_product", "(:a, :a, 'X')"), ("purge_demo_account", "(:a, :a, 20)"), ("purge_demo_invoice_audit", "(:a)")):
        with pytest.raises(DBAPIError, match="does not exist"):
            with app_conn(user_id=uid, role=role, commit=True) as c:
                run(c, f"select {fn}{args}", a=world.admin)
    assert _present() == []


def test_even_the_owner_has_nothing_to_call(world):
    with pytest.raises(DBAPIError, match="does not exist"):
        with owner_ctx_conn(user_id=world.admin, role="ADMIN") as c:
            run(c, "select purge_demo_invoice_audit(:a)", a=world.admin)


def test_the_rollback_is_a_no_op_and_never_recreates_a_function_or_a_grant(world):
    osql(_sql("0055_retire_purge_functions.up.sql"))
    osql(_sql("0055_retire_purge_functions.down.sql"))
    assert _present() == []
    assert osql("select count(*) from pg_proc p, aclexplode(p.proacl) a where p.proname like 'purge\\_%'")[0][0] == 0
    # and from the baseline: the rollback does not turn back what 0055 dropped
    _baseline()
    osql(_sql("0055_retire_purge_functions.up.sql"))
    osql(_sql("0055_retire_purge_functions.down.sql"))
    assert _present() == []


def test_replaying_a_historical_script_after_0055_is_closed_again_by_0053_and_0055(world):
    osql(_sql("0055_retire_purge_functions.up.sql"))
    osql(_sql("0026_purge_demo_invoice_audit.up.sql"))                  # someone replays an old migration
    assert _present() == ["purge_demo_invoice_audit"]
    osql(_sql("0053_restrict_purge_functions.up.sql"))
    assert osql("select has_function_privilege('inaivo_app', 'purge_demo_invoice_audit(uuid)', 'execute')")[0][0] is False
    osql(_sql("0055_retire_purge_functions.up.sql"))
    assert _present() == []


def test_a_dependent_object_stops_the_drop_instead_of_being_dropped_with_it(world):
    _baseline()
    osql("create view zz_depends_on_purge as select purge_demo_invoice_audit('00000000-0000-0000-0000-000000000000'::uuid) as x where false")
    try:
        with pytest.raises(DBAPIError, match="depend"):
            osql(_sql("0055_retire_purge_functions.up.sql"))
        assert "purge_demo_invoice_audit" in _present()
    finally:
        osql("drop view if exists zz_depends_on_purge")


def test_no_application_code_or_cli_command_reaches_a_purge_function():
    hits = [str(p.relative_to(APP)) for p in APP.rglob("*.py") if "purge_" in p.read_text(encoding="utf-8") or "purge-" in p.read_text(encoding="utf-8")]
    assert hits == []
    with pytest.raises(ModuleNotFoundError):
        importlib.import_module("app.data_corrections")
    from app import catalogue_update, cli
    assert not hasattr(catalogue_update, "purge_product")
    for cmd in ("purge-product", "purge-catalogue-products", "purge-demo-invoice-audit", "purge-demo-account", "purge-demo-customers"):
        assert cli.main(["app.cli", cmd, "--admin-phone", "0000000000"]) == 2        # unknown command: usage text, no database access
