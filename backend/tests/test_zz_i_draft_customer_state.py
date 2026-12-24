"""I: the D3 function order_draft_customer_state(uuid), which replaces the (excluded) 0061 for the draft blocker.

A salesman cannot read a customer who left his route (the 0008 policy is deliberately unchanged), yet his draft must say WHY it is blocked: inactive customer, or no longer on his route.
The function returns one word (OK / INACTIVE / NOT_ON_ROUTE) only for a customer named on one of the caller's own open drafts. These tests try to make it leak more or answer wrongly:
arbitrary ids, another salesman's customer, other roles, no identity, closed drafts, changed route assignments, inactive customers; and prove no customer row becomes readable."""
import uuid

import pytest
from sqlalchemy import text

from tests.conftest import app_conn, osql
from tests.test_zz_g_drafts_payment_stock import _only, new_draft, post
from tests.test_zz_p1_order_preparation_db import flow_on  # noqa: F401  (fixture)

ALLOWED = {"OK", "INACTIVE", "NOT_ON_ROUTE", None}


def state(user, role, customer, auth=True):
    with app_conn(user_id=user, role=role, auth=auth) as c:
        return c.execute(text("select order_draft_customer_state(:c)"), {"c": str(customer) if customer is not None else None}).scalar()


def can_read_customer(user, role, customer):
    with app_conn(user_id=user, role=role, auth=True) as c:
        return c.execute(text("select count(*) from customers where id = :c"), {"c": str(customer)}).scalar()


def second_salesman(world):
    """A second salesman on a route of his own (customer 2 lives there)."""
    s = world.s
    u = osql("insert into users (full_name, phone, password_hash, role, email) values (:n, :p, (select password_hash from users where id = :o), 'SALESMAN', :e) returning id",
             n="Other Sales", p="9" + uuid.uuid4().int.__str__()[:9], o=world.salesman, e=f"other.sales.{s}@example.com")[0][0]
    r = osql("insert into routes (route_name, route_code) values (:n, :c) returning id", n=f"Other Route {s}", c=f"O{s}".upper()[:30])[0][0]
    osql("insert into salesman_route_assignments (salesman_id, route_id, effective_from) values (:s, :r, current_date - 30)", s=u, r=r)
    osql("insert into customer_route_assignments (customer_id, route_id, effective_from) values (:c, :r, current_date - 30)", c=world.cust2, r=r)
    return u, r


def test_definition_grants_and_ownership_are_exactly_what_was_reviewed(world):
    row = osql("select p.prosecdef, p.provolatile, p.proconfig, pg_get_userbyid(p.proowner), p.prorettype::regtype::text from pg_proc p where proname = 'order_draft_customer_state'")[0]
    assert row[0] is True and row[1] == "s" and row[4] == "text"
    assert row[2] and any(x.replace(" ", "") == "search_path=public,pg_temp" for x in row[2])
    assert osql("select rolbypassrls from pg_roles where rolname = :r", r=row[3])[0][0] is False
    assert osql("select has_function_privilege('inaivo_app', 'order_draft_customer_state(uuid)', 'execute')")[0][0] is True
    assert osql("select has_function_privilege('public', 'order_draft_customer_state(uuid)', 'execute')")[0][0] is False
    for r in ("anon", "authenticated"):
        if osql("select count(*) from pg_roles where rolname = :r", r=r)[0][0]:
            assert osql("select has_function_privilege(:r, 'order_draft_customer_state(uuid)', 'execute')", r=r)[0][0] is False


def test_own_draft_customer_on_route_is_ok_and_no_customer_row_is_readable_after_leaving_the_route(client, world, flow_on):
    world.stock(world.product, 500)
    new_draft(client, world, "salesman", world.cust1, cases=1)
    assert state(world.salesman, "SALESMAN", world.cust1) == "OK"
    osql("delete from customer_route_assignments where customer_id = :c", c=world.cust1)
    assert state(world.salesman, "SALESMAN", world.cust1) == "NOT_ON_ROUTE"
    assert can_read_customer(world.salesman, "SALESMAN", world.cust1) == 0                      # the read boundary did not move: he still cannot see the customer


@pytest.mark.usefixtures("route_limits")
def test_inactive_wins_over_route_and_route_changes_are_followed(client, world, flow_on):
    world.stock(world.product, 500)
    new_draft(client, world, "salesman", world.cust1, cases=1)
    _, other_route = second_salesman(world)
    osql("update customer_route_assignments set effective_to = current_date - 1 where customer_id = :c", c=world.cust1)
    osql("insert into customer_route_assignments (customer_id, route_id, effective_from) values (:c, :r, current_date)", c=world.cust1, r=other_route)   # moved to a route he does not work
    assert state(world.salesman, "SALESMAN", world.cust1) == "NOT_ON_ROUTE"
    osql("update customers set status = 'INACTIVE' where id = :c", c=world.cust1)
    assert state(world.salesman, "SALESMAN", world.cust1) == "INACTIVE"                         # inactive is reported first, whatever the route
    osql("update customers set status = 'ACTIVE' where id = :c", c=world.cust1)
    osql("insert into salesman_route_assignments (salesman_id, route_id, effective_from) values (:s, :r, current_date)", s=world.salesman, r=other_route)   # he is given that route
    assert state(world.salesman, "SALESMAN", world.cust1) == "OK"


def test_arbitrary_ids_customers_without_a_draft_and_null_get_nothing(client, world, flow_on):
    world.stock(world.product, 500)
    new_draft(client, world, "salesman", world.cust1, cases=1)
    second_salesman(world)
    assert state(world.salesman, "SALESMAN", uuid.uuid4()) is None                              # a random id
    assert state(world.salesman, "SALESMAN", world.cust2) is None                               # a real customer he never drafted for (also on another salesman's route)
    assert state(world.salesman, "SALESMAN", None) is None


@pytest.mark.usefixtures("route_limits")
def test_another_salesman_cannot_learn_anything_about_a_customer_drafted_by_someone_else(client, world, flow_on):
    world.stock(world.product, 500)
    new_draft(client, world, "salesman", world.cust1, cases=1)
    other, _ = second_salesman(world)
    assert state(other, "SALESMAN", world.cust1) is None                                        # not his draft: same answer as a missing customer
    osql("update customers set status = 'INACTIVE' where id = :c", c=world.cust1)
    assert state(other, "SALESMAN", world.cust1) is None                                        # even when the customer is inactive: no status leaks across salesmen
    assert can_read_customer(other, "SALESMAN", world.cust1) == 0


@pytest.mark.parametrize("who,role", [("admin", "ADMIN"), ("office", "OFFICE_STAFF"), ("cust_user1", "CUSTOMER"), ("cust_user2", "CUSTOMER")])
def test_every_other_role_gets_nothing_even_for_the_drafted_customer(client, world, flow_on, who, role):
    world.stock(world.product, 500)
    new_draft(client, world, "salesman", world.cust1, cases=1)
    assert state(getattr(world, who), role, world.cust1) is None


def test_no_identity_and_a_wrong_role_for_the_user_get_nothing(client, world, flow_on):
    world.stock(world.product, 500)
    new_draft(client, world, "salesman", world.cust1, cases=1)
    assert state(None, None, world.cust1, auth=False) is None
    assert state(world.salesman, None, world.cust1) is None
    assert state(None, "SALESMAN", world.cust1) is None
    assert state(world.salesman, "ADMIN", world.cust1) is None                                  # a salesman user presenting another role is not answered as a salesman


def test_closed_drafts_are_not_a_reason_to_answer(client, world, flow_on):
    world.stock(world.product, 500)
    d = new_draft(client, world, "salesman", world.cust1, cases=1).json()
    assert state(world.salesman, "SALESMAN", world.cust1) == "OK"
    osql("update order_drafts set status = 'DISCARDED' where id = :d", d=d["id"])
    assert state(world.salesman, "SALESMAN", world.cust1) is None                               # a discarded draft no longer entitles him to any answer


def test_the_answer_is_always_one_of_three_words_or_null(client, world, flow_on):
    world.stock(world.product, 500)
    new_draft(client, world, "salesman", world.cust1, cases=1)
    for mutate in (None, "delete from customer_route_assignments where customer_id = :c", "update customers set status = 'INACTIVE' where id = :c"):
        if mutate:
            osql(mutate, c=world.cust1)
        assert state(world.salesman, "SALESMAN", world.cust1) in ALLOWED


def test_the_draft_blocker_api_separates_inactive_from_not_on_your_route(client, world, flow_on):
    world.stock(world.product, 500)
    d = new_draft(client, world, "salesman", world.cust1, cases=1).json()
    osql("delete from customer_route_assignments where customer_id = :c", c=world.cust1)
    assert _only(client, world, "salesman")[0]["blocker"]["code"] == "CUSTOMER_NOT_ON_YOUR_ROUTE"
    osql("update customers set status = 'INACTIVE' where id = :c", c=world.cust1)
    assert _only(client, world, "salesman")[0]["blocker"]["code"] == "CUSTOMER_INACTIVE"
    r = post(client, world, "salesman", f"/order-drafts/{d['id']}/submit", {"rev": 1})
    assert r.status_code >= 400 and osql("select status from order_drafts where id = :d", d=d["id"])[0][0] == "DRAFT"
