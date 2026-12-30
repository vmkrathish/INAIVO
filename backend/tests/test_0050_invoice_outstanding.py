"""Migration 0050: the runtime role can no longer call invoice_customer_outstanding(uuid, uuid) directly.
Before 0050 a CUSTOMER session running SQL as inaivo_app could read another customer's outstanding balance. Test database only; every amount is a test value."""
import os
from decimal import Decimal as D

import pytest
from sqlalchemy.exc import DBAPIError

from tests.conftest import app_conn, osql, run
from tests.test_invoices import API, H, L, agency, draft, drinks, get, issue  # noqa: F401  (fixtures)
from tests.test_payments_phase1 import issued, owed, pay, paid

PROPOSED = os.path.join(os.path.dirname(__file__), "..", "alembic", "proposed")
SIG = "public.invoice_customer_outstanding(uuid, uuid)"


def _sql(name):
    return open(os.path.join(PROPOSED, name), encoding="utf-8").read()


def _up():
    osql(_sql("0050_revoke_invoice_customer_outstanding_execute.up.sql"))


def _down():
    osql(_sql("0050_revoke_invoice_customer_outstanding_execute.down.sql"))


def _can(role):
    return osql("select has_function_privilege(:r, cast(:s as regprocedure), 'execute')", r=role, s=SIG)[0][0]


@pytest.fixture
def restore_0050():
    yield
    _up()          # whatever a test did, the suite continues on the migrated schema


def _direct(world, customer, user, role="CUSTOMER"):
    """What a customer session can do by running SQL as the runtime role."""
    with app_conn(user_id=user, role=role) as c:
        return run(c, "select invoice_customer_outstanding(:c, null)", c=customer)[0][0]


# ------------------------------------------------------------------ permissions ---------------------------------------------------------------------------------

def test_the_runtime_role_and_every_outside_role_lose_execute_but_the_owner_keeps_it():
    assert _can("inaivo_app") is False
    for role in ("anon", "authenticated"):
        if osql("select count(*) from pg_roles where rolname = :r", r=role)[0][0]:
            assert _can(role) is False, role
    assert osql("select p.proacl is null or exists (select 1 from aclexplode(p.proacl) a where a.grantee = 0) from pg_proc p where p.oid = cast(:s as regprocedure)", s=SIG)[0][0] is False   # not PUBLIC
    assert osql("select has_function_privilege(current_user, cast(:s as regprocedure), 'execute')", s=SIG)[0][0] is True    # the owner (and so every DEFINER caller) keeps it
    assert osql("select prosecdef from pg_proc where oid = cast(:s as regprocedure)", s=SIG)[0][0] is True


def test_a_customer_session_cannot_execute_it_for_itself_or_for_anyone_else(world, agency, drinks, client):
    issued(client, world, [L(drinks["coca"], cases=1)], customer=world.cust2)
    for target in (world.cust1, world.cust2):
        with pytest.raises(DBAPIError) as e:
            _direct(world, target, world.cust_user1)
        assert "permission denied" in str(e.value).lower()


@pytest.mark.parametrize("role,who", [("ADMIN", "admin"), ("OFFICE_STAFF", "office"), ("SALESMAN", "salesman")])
def test_no_role_can_execute_it_through_the_runtime_connection_either(world, role, who):
    with pytest.raises(DBAPIError):
        _direct(world, world.cust1, getattr(world, who), role=role)


# ------------------------------------------------------------------ cross-customer leakage, before and after ----------------------------------------------------

def test_leak_before_0050_and_none_after(client, world, agency, drinks, restore_0050):
    issued(client, world, [L(drinks["coca"], cases=1)], customer=world.cust2)        # 910 owed by customer two
    other = owed(world.cust2)
    assert other == D("910")
    # RLS: customer one sees none of customer two's invoices
    with app_conn(user_id=world.cust_user1, role="CUSTOMER") as c:
        assert run(c, "select count(*) from invoices where customer_id = :c", c=world.cust2)[0][0] == 0
    _down()                                                                         # the state before 0050
    assert D(str(_direct(world, world.cust2, world.cust_user1))) == other           # LEAK: another customer's balance read by a customer session
    _up()
    with pytest.raises(DBAPIError):
        _direct(world, world.cust2, world.cust_user1)                               # closed again


# ------------------------------------------------------------------ legitimate callers are unaffected -----------------------------------------------------------

def test_invoice_create_issue_and_office_payment_still_work_and_balances_are_right(client, world, agency, drinks):
    a = issued(client, world, [L(drinks["coca"], cases=1)])                          # 910 for customer one
    b = issued(client, world, [L(drinks["fanta"], cases=1)], customer=world.cust2)
    base2 = owed(world.cust2)
    assert owed(world.cust1) == D("910")
    r = pay(client, world, a, "400")                                                # office payment: payment_record (DEFINER) calls the function
    assert r.status_code == 201, r.text
    assert paid(a) == D("400") and owed(world.cust1) == D("510")
    assert get(client, world, a).json()["displayStatus"] == "PARTIALLY_PAID"
    assert owed(world.cust2) == base2                                                # no effect on the other customer
    assert pay(client, world, a, "510").status_code == 201 and owed(world.cust1) == D("0")
    assert pay(client, world, a, "1", method="UPI").status_code == 409                             # nothing left to pay
    assert get(client, world, b).status_code == 200


def test_admin_can_create_issue_and_receive_payment_too(client, world, agency, drinks):
    d = draft(client, world, [L(drinks["coca"], cases=1)])
    assert issue(client, world, d["id"]).status_code == 200
    assert pay(client, world, d["id"], "100", who="admin").status_code == 201
    assert paid(d["id"]) == D("100") and owed(world.cust1) == D("810")


def test_editing_a_draft_still_reads_the_balance_through_invoice_write_lines(client, world, agency, drinks):
    issued(client, world, [L(drinks["coca"], cases=1)])
    d = draft(client, world, [L(drinks["fanta"], cases=1)])      # invoice_write_lines (DEFINER) runs the credit check against the outstanding function
    assert d["id"]


# ------------------------------------------------------------------ the migration itself --------------------------------------------------------------------------

def test_0050_is_idempotent_and_reversible(restore_0050):
    _up(); _up(); assert _can("inaivo_app") is False
    _down(); assert _can("inaivo_app") is True
    _down(); assert _can("inaivo_app") is True
    _up(); assert _can("inaivo_app") is False


def test_0050_does_nothing_where_the_function_is_absent(restore_0050):
    # dropping the function would be destructive on the shared test schema: the guard is checked on the script text
    up = _sql("0050_revoke_invoice_customer_outstanding_execute.up.sql")
    assert "to_regprocedure" in up and "if f is null then return" in up
    down = _sql("0050_revoke_invoice_customer_outstanding_execute.down.sql")
    assert "to_regprocedure" in down and "if f is null then return" in down
