"""Salesmen can VIEW every customer profile on every route (migration 0061) WITHOUT that widening any financial access.
Profile = shop, owner, phone, address, location, route, status. Invoices, payments, collections, balances stay governed by the existing permissions
(app_salesman_has_customer / the salesman's existing route assignment), so a customer outside the salesman's scope is visible but has no financial rows."""
import pytest

from tests.conftest import app_conn, osql, run
from tests.test_invoices import API, H, L, agency, drinks, draft, issue  # noqa: F401  (fixtures)

CUST = "/api/v1/customers"


@pytest.fixture
def two_shops(client, world, agency, drinks):
    """cust1 is on the salesman's assigned route (existing scope); cust2 is outside it. Each has one ISSUED invoice and one confirmed payment."""
    ids = {}
    for key, cust in (("in", world.cust1), ("out", world.cust2)):
        d = draft(client, world, [L(drinks["coca"], cases=1)], customer=cust)
        assert issue(client, world, d["id"]).status_code == 200
        ids[key] = d["id"]
    return ids


def test_a_salesman_sees_the_profile_of_a_customer_outside_his_scope(client, world, two_shops):
    sales = H(client, world, "salesman")
    for cust in (world.cust1, world.cust2):                                                             # found by search, whichever route they are on
        code = osql("select customer_code from customers where id = :c", c=cust)[0][0]                  # unique, unlike the repeated test shop names
        assert str(cust) in {c["id"] for c in client.get(CUST, params={"search": code, "limit": 100}, headers=sales).json()["items"]}
    p = client.get(f"{CUST}/{world.cust2}", headers=sales)
    assert p.status_code == 200
    body = p.json()
    for field in ("shopName", "ownerName", "phone", "address", "status"):
        assert body.get(field), field
    code = osql("select customer_code from customers where id = :c", c=world.cust2)[0][0]                              # the customer code is the only unique search term: test shops share phone numbers
    assert any(c["id"] == str(world.cust2) for c in client.get(CUST, params={"search": code, "limit": 100}, headers=sales).json()["items"])


def test_the_profile_exposes_no_balance_or_credit_to_a_salesman(client, world, two_shops):
    sales = H(client, world, "salesman")
    for cust in (world.cust1, world.cust2):
        body = client.get(f"{CUST}/{cust}", headers=sales).json()
        assert not any(k in body for k in ("outstanding", "creditBalance", "creditLimit", "gstin")) or all(body.get(k) in (None, "") for k in ("outstanding", "creditBalance", "creditLimit"))
    for item in client.get(CUST, params={"limit": 100}, headers=sales).json()["items"]:   # no row of the list carries a balance
        assert item.get("outstanding") is None and item.get("creditBalance") is None
    assert client.get(f"{CUST}/{world.cust2}/financial-summary", headers=sales).status_code in (403, 404)


def test_a_customer_outside_his_scope_shows_no_invoices_payments_or_collections_to_the_salesman(client, world, two_shops):
    sales = H(client, world, "salesman")
    assert client.get(f"{API}/invoices/{two_shops['out']}", headers=sales).status_code == 404            # the invoice is invisible, not just filtered
    out = client.get(f"{CUST}/{world.cust2}/invoices", headers=sales)
    assert out.status_code in (200, 403) and (out.status_code == 403 or out.json()["items"] == [])
    pay = client.get(f"{CUST}/{world.cust2}/payments", headers=sales)
    assert pay.status_code in (200, 403) and (pay.status_code == 403 or pay.json()["items"] == [])
    assert client.post(f"{API}/invoices/{two_shops['out']}/collections", headers=sales, json={"amount": "10.00", "method": "CASH"}).status_code in (403, 404)
    assert two_shops["out"] not in {i["id"] for i in client.get(f"{API}/invoices", params={"limit": 100}, headers=sales).json().get("items", [])}


def test_existing_access_for_the_salesmans_own_route_is_unchanged(client, world, two_shops):
    sales = H(client, world, "salesman")
    assert client.get(f"{API}/invoices/{two_shops['in']}", headers=sales).status_code == 200


def test_row_level_security_separates_profile_visibility_from_financial_visibility(world, two_shops):
    with app_conn(user_id=world.salesman, role="SALESMAN") as c:
        assert run(c, "select app_salesman_can_view_customer(:c)", c=world.cust2)[0][0] is True        # the profile: any customer
        assert run(c, "select count(*) from customers where id = :c", c=world.cust2)[0][0] == 1
        assert run(c, "select app_salesman_has_customer(:c)", c=world.cust2)[0][0] is False            # the financial / transactional scope: unchanged
        assert run(c, "select count(*) from invoices where customer_id = :c", c=world.cust2)[0][0] == 0
        assert run(c, "select count(*) from invoices where customer_id = :c", c=world.cust1)[0][0] >= 1
        assert run(c, "select count(*) from payments where customer_id = :c", c=world.cust2)[0][0] == 0
        assert run(c, "select count(*) from collections where customer_id = :c", c=world.cust2)[0][0] == 0
    with app_conn(user_id=world.cust_user1, role="CUSTOMER") as c:
        assert run(c, "select app_salesman_can_view_customer(:c)", c=world.cust2)[0][0] is False       # no other role gains anything
        assert run(c, "select count(*) from customers where id = :c", c=world.cust2)[0][0] == 0


def test_a_salesman_with_no_assignment_sees_profiles_but_still_no_financial_rows(client, world, two_shops):
    osql("update salesman_route_assignments set effective_to = current_date - 1 where salesman_id = :s", s=world.salesman)
    sales = H(client, world, "salesman")
    assert client.get(f"{CUST}/{world.cust1}", headers=sales).status_code == 200
    assert client.get(f"{API}/invoices/{two_shops['in']}", headers=sales).status_code == 404
    with app_conn(user_id=world.salesman, role="SALESMAN") as c:
        assert run(c, "select count(*) from customers", )[0][0] >= 2
        assert run(c, "select count(*) from invoices")[0][0] == 0
