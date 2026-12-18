"""H: security review of the proposed D2 function invoice_has_pending_payment(uuid). Test database only.

The function is SECURITY DEFINER so a customer can learn ONE boolean ("a payment on my invoice awaits verification") although payments are row-protected. These tests try to make it
leak more: another customer's invoice, forged identity, no identity, wrong roles, other payment states, and prove nothing but a boolean leaves and EXECUTE is held by the runtime role only."""
import uuid
from decimal import Decimal as D

import pytest
from sqlalchemy import text

from tests.conftest import IDENTITY_MODE, app_conn, osql
from tests.test_zz_d_approval_and_invoice import invoices_of, issue as issue_order, ready
from tests.test_zz_d_approval_and_invoice import profile  # noqa: F401
from tests.test_zz_p1_order_preparation_api import put
from tests.test_zz_p1_order_preparation_db import flow_on  # noqa: F401  (fixture)

CTX = {"admin": ("ADMIN", "admin"), "office": ("OFFICE_STAFF", "office"), "salesman": ("SALESMAN", "salesman"), "cust1": ("CUSTOMER", "cust_user1"), "cust2": ("CUSTOMER", "cust_user2")}


def flag(world, who, invoice_id):
    role, attr = CTX[who]
    with app_conn(user_id=getattr(world, attr), role=role, auth=True) as c:
        return c.execute(text("select invoice_has_pending_payment(:i)"), {"i": str(invoice_id)}).scalar()


def add_payment(world, invoice_id, status, amount="10", customer=None, allocate=False):
    pid = osql("insert into payments (customer_id, payment_reference, payment_method, amount, status, received_by, context_invoice_id) values (:c, :r, 'UPI', :a, :s, :u, :i) returning id",
               c=customer or world.cust1, r="REF-" + uuid.uuid4().hex[:10], a=D(amount), s=status, u=world.salesman, i=invoice_id)[0][0]
    if allocate:
        osql("insert into payment_allocations (payment_id, invoice_id, allocated_amount) values (:p, :i, :a)", p=pid, i=invoice_id, a=D(amount))
    return pid


@pytest.fixture
def make_inv(client, world, flow_on, monkeypatch):
    monkeypatch.setattr("app.api.v1.payments.PAYMENTS_PAUSED", False)
    profile(client, world)

    def make(who="cust_user1"):
        oid = ready(client, world, cases=1, loose=0, who=who)
        assert put(client, world, "admin", f"/orders/{oid}/discount", {"expectedRev": osql("select billing_rev from orders where id = :o", o=oid)[0][0], "type": "PERCENT", "value": "0", "confirm": True}).status_code in (200, 201)
        assert issue_order(client, world, oid).status_code == 200
        return invoices_of(oid)[0][0]
    return make


@pytest.fixture
def inv(make_inv):
    return make_inv()


def test_grants_ownership_and_definition_are_exactly_what_was_reviewed(world):
    row = osql("select p.prosecdef, p.provolatile, p.proconfig, pg_get_userbyid(p.proowner), p.prorettype::regtype::text, p.proargtypes::text from pg_proc p where proname = 'invoice_has_pending_payment'")[0]
    assert row[0] is True and row[1] == "s" and row[4] == "boolean"                                      # security definer, STABLE (cannot write), returns a boolean
    assert row[2] and any(x.replace(" ", "") == "search_path=public,pg_temp" for x in row[2])           # pinned search_path, pg_temp last: no object shadowing
    assert osql("select rolbypassrls from pg_roles where rolname = :r", r=row[3])[0][0] is False         # the definer role does not bypass RLS by attribute (the function's own checks are the only gate)
    for role, expected in (("inaivo_app", True),):
        assert osql("select has_function_privilege(:r, 'invoice_has_pending_payment(uuid)', 'execute')", r=role)[0][0] is expected
    assert osql("select has_function_privilege('public', 'invoice_has_pending_payment(uuid)', 'execute')")[0][0] is False        # PUBLIC revoked
    for r in ("anon", "authenticated"):                                                                  # the Supabase API roles, where they exist
        if osql("select count(*) from pg_roles where rolname = :r", r=r)[0][0]:
            assert osql("select has_function_privilege(:r, 'invoice_has_pending_payment(uuid)', 'execute')", r=r)[0][0] is False, r
    grantees = {r[0] for r in osql("select a.grantee::regrole::text from pg_proc p, aclexplode(p.proacl) a where p.proname = 'invoice_has_pending_payment'")}
    assert grantees <= {"inaivo_app", row[3]}, grantees                                                  # nobody but the runtime role and the owner, and no PUBLIC (grantee 0) entry


def test_only_a_boolean_is_exposed_and_it_never_changes_any_payment(client, world, inv):
    pid = add_payment(world, inv, "PENDING", "25")
    before = osql("select status, amount, payment_reference, verified_by from payments where id = :p", p=pid)[0]
    for who in CTX:
        assert flag(world, who, inv) in (True, False)
    assert osql("select status, amount, payment_reference, verified_by from payments where id = :p", p=pid)[0] == before    # reading the flag never confirms, flags or alters a payment
    assert osql("select count(*) from payment_allocations where payment_id = :p", p=pid)[0][0] == 0                         # and a PENDING payment has no allocation: not in the confirmed paid_total
    paid = osql("select coalesce(paid_total, 0) from v_invoice_payment_summary where invoice_id = :i", i=inv)
    assert (paid[0][0] if paid else 0) == 0


@pytest.mark.parametrize("who,expected", [("cust1", True), ("cust2", False), ("salesman", True), ("office", True), ("admin", True)])
def test_each_role_gets_the_right_answer_for_cust1s_invoice(client, world, inv, who, expected):
    add_payment(world, inv, "PENDING")
    assert flag(world, who, inv) is expected


def test_a_customer_cannot_probe_another_customers_invoice_ids_and_a_missing_id_looks_identical(client, world, make_inv):
    mine, theirs = make_inv("cust_user1"), make_inv("cust_user2")
    add_payment(world, mine, "PENDING")
    add_payment(world, theirs, "PENDING", customer=world.cust2)
    assert flag(world, "cust1", mine) is True and flag(world, "cust1", theirs) is False                  # each customer sees only the invoice that is theirs
    assert flag(world, "cust2", theirs) is True and flag(world, "cust2", mine) is False
    assert flag(world, "cust2", mine) == flag(world, "cust2", uuid.uuid4())                              # someone else's invoice answers exactly like an id that does not exist
    assert flag(world, "cust1", uuid.uuid4()) is False


def test_a_salesman_follows_the_customer_route_rule(client, world, make_inv):
    mine, offroute = make_inv("cust_user1"), make_inv("cust_user2")
    add_payment(world, mine, "PENDING")
    add_payment(world, offroute, "PENDING", customer=world.cust2)
    assert flag(world, "salesman", mine) is True                                                         # his route customer
    assert flag(world, "salesman", offroute) is False                                                    # a customer off his route
    osql("delete from customer_route_assignments where customer_id = :c", c=world.cust1)                # route removed
    assert flag(world, "salesman", mine) is False


@pytest.mark.parametrize("status,expected", [("PENDING", True), ("CONFIRMED", False), ("REJECTED", False), ("CANCELLED", False), ("REVERSED", False), ("FAILED", False)])
def test_only_a_pending_payment_sets_the_flag(client, world, inv, status, expected):
    add_payment(world, inv, status, allocate=(status == "CONFIRMED"))
    for who in ("cust1", "office", "admin", "salesman"):
        assert flag(world, who, inv) is expected, (who, status)


def test_several_payments_and_allocations_give_the_right_boolean(client, world, make_inv):
    a, b = make_inv("cust_user1"), make_inv("cust_user1")
    for amount in ("30", "20"):
        add_payment(world, a, "CONFIRMED", amount, allocate=True)
    add_payment(world, a, "REJECTED", "5")
    assert flag(world, "cust1", a) is False                                                              # confirmed allocations and a rejected payment never raise it
    add_payment(world, a, "PENDING", "7")
    assert flag(world, "cust1", a) is True                                                               # one pending among many is enough
    add_payment(world, a, "PENDING", "9")
    assert flag(world, "cust1", a) is True
    assert flag(world, "cust1", b) is False                                                              # a pending payment on one invoice never marks another of the same customer
    paid = osql("select paid_total from v_invoice_payment_summary where invoice_id = :i", i=a)[0][0]
    assert paid == D("50")                                                                               # only the confirmed allocations are in the paid total


def test_no_identity_gives_false_and_the_owner_connection_has_no_identity(client, world, inv):
    add_payment(world, inv, "PENDING")
    assert osql("select invoice_has_pending_payment(:i)", i=inv)[0][0] is False                           # no app identity (app_role() is null): denied
    with app_conn() as c:                                                                                # the runtime role with an anonymous context
        assert c.execute(text("select invoice_has_pending_payment(:i)"), {"i": str(inv)}).scalar() is False
    with app_conn(role="CUSTOMER") as c:                                                                 # a role but no user: no customer id to match
        assert c.execute(text("select invoice_has_pending_payment(:i)"), {"i": str(inv)}).scalar() is False


@pytest.mark.skipif(IDENTITY_MODE != "strict", reason="forged plain settings are ignored only where ID1/ID2 are enforced")
@pytest.mark.parametrize("role", ["ADMIN", "OFFICE_STAFF", "SALESMAN", "CUSTOMER"])
def test_forged_identity_settings_cannot_read_the_flag(client, world, inv, role):
    add_payment(world, inv, "PENDING")
    with app_conn() as c:                                                                                # anonymous signed context, then forge the old plain settings
        c.exec_driver_sql("select set_config('app.role', %s, true), set_config('app.user_id', %s, true), set_config('app.auth', 'on', true)", (role, str(world.admin if role != "CUSTOMER" else world.cust_user1)))
        assert c.execute(text("select invoice_has_pending_payment(:i)"), {"i": str(inv)}).scalar() is False


def test_a_customer_session_still_cannot_read_the_payment_row_only_the_flag(client, world, inv):
    pid = add_payment(world, inv, "PENDING", "42")
    with app_conn(user_id=world.cust_user1, role="CUSTOMER", auth=True) as c:
        assert c.execute(text("select count(*) from payments where id = :p"), {"p": str(pid)}).scalar() == 0     # RLS still hides the row itself
        assert c.execute(text("select count(*) from payment_allocations where payment_id = :p"), {"p": str(pid)}).scalar() == 0
        assert c.execute(text("select invoice_has_pending_payment(:i)"), {"i": str(inv)}).scalar() is True
