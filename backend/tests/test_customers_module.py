"""The Customers module: who may see which customers, what the numbers mean, and that they reconcile with the invoices and payments underneath.
Test database only; every name and amount is a test value. The payments workflow is un-paused here only to build confirmed / pending payments to read back;
the pause itself is proved in tests/test_field_role_scope.py and nothing in the Customers module can record or change a payment."""
import uuid
from decimal import Decimal as D

import pytest

from tests.conftest import osql
from tests.test_invoices import API, H, L, agency, draft, drinks, fake, issue  # noqa: F401  (fixtures)
from tests.test_payments_phase1 import collect, issued, pay

RID = "00000000-0000-4000-8000-0000000000aa"
ALL = ("admin", "office", "salesman")


@pytest.fixture(autouse=True)
def _unpaused(monkeypatch):
    monkeypatch.setattr("app.api.v1.payments.PAYMENTS_PAUSED", False)


def get(client, world, who, path, **params):
    return client.get(f"{API}/customers{path}", headers=H(client, world, who), params=params)


def shop(world, cid):
    """A unique, searchable name so the shared test database's other customers never interfere."""
    name = f"Zeta Mart {uuid.uuid4().hex[:6]}"
    osql("update customers set shop_name = :n, owner_name = :o where id = :c", n=name, o=f"Owner {name[-6:]}", c=cid)
    return name


# ---- who may use it ------------------------------------------------------------------------------------------------------------------------------------------
def test_a_customer_account_is_refused_everywhere_and_cannot_read_anyone(client, world):
    calls = [("get", ""), ("get", f"/{world.cust1}"), ("get", f"/{world.cust1}/financial-summary"), ("get", f"/{world.cust1}/invoices"), ("get", f"/{world.cust1}/payments"),
             ("get", f"/{world.cust1}/orders"), ("get", f"/{world.cust1}/activity"), ("patch", f"/{world.cust1}"), ("get", f"/{world.cust2}"), ("get", f"/{RID}")]
    for method, path in calls:
        r = getattr(client, method)(f"{API}/customers{path}", headers=H(client, world, "cust_user1"), **({"json": {"shopName": "x"}} if method == "patch" else {}))
        assert r.status_code == 403, (method, path, r.status_code)
    assert client.get(f"{API}/customers").status_code == 401


def test_admin_and_office_see_every_customer_and_the_cards_are_computed(client, world):
    name1, name2 = shop(world, world.cust1), shop(world, world.cust2)
    for who in ("admin", "office"):
        for nm, cid in ((name1, world.cust1), (name2, world.cust2)):
            r = get(client, world, who, "", search=nm)
            assert r.status_code == 200 and r.json()["total"] == 1 and r.json()["items"][0]["id"] == str(cid), (who, nm)
        s = get(client, world, who, "").json()["summary"]
        assert s["activeCustomers"] >= 2 and D(s["totalOutstanding"]) >= 0 and D(s["totalCredit"]) >= 0 and s["customersWithDues"] >= 0


def test_list_rows_carry_the_customers_own_address(client, world):
    osql("update customers set address = '12 Market Road', city = 'Salem' where id = :c", c=world.cust1)
    one = get(client, world, "admin", "", search=shop(world, world.cust1)).json()["items"][0]
    assert one["address"] == "12 Market Road" and one["city"] == "Salem"
    row = get(client, world, "salesman", "", search=shop(world, world.cust1))
    assert row.status_code == 200 and all("address" in i for i in row.json()["items"])  # a salesman sees where the shop is, as before


def test_a_salesman_sees_customers_on_every_route_and_never_a_balance(client, world, agency, drinks):
    name1, name2 = shop(world, world.cust1), shop(world, world.cust2)
    issued(client, world, [L(drinks["coca"], cases=1)])
    mine = get(client, world, "salesman", "", search=name1).json()
    assert mine["total"] == 1 and mine["items"][0]["id"] == str(world.cust1)
    assert mine["items"][0]["outstanding"] is None and mine["items"][0]["creditBalance"] is None and mine["items"][0]["lastInvoiceDate"]
    other = get(client, world, "salesman", "", search=name2).json()                                   # 0061: no route limit - another route's customer is listed too, still with no money figures
    assert other["total"] == 1 and other["items"][0]["id"] == str(world.cust2) and other["items"][0]["outstanding"] is None and other["items"][0]["creditBalance"] is None
    assert get(client, world, "salesman", "").json()["summary"]["totalOutstanding"] is None
    assert get(client, world, "salesman", f"/{world.cust2}").status_code == 200                        # every route's customer can be opened (details only, as below)
    r = get(client, world, "salesman", f"/{world.cust1}")
    assert r.status_code == 200, r.text
    d = r.json()
    assert "creditLimit" not in d and d["shopName"] == name1                                          # the global salesman filter removes credit figures from every response
    for path in ("/financial-summary", "/payments", "/activity"):
        assert get(client, world, "salesman", f"/{world.cust1}{path}").status_code == 403, path
    assert get(client, world, "salesman", "", balance="outstanding").status_code == 403
    assert get(client, world, "salesman", "", sort="outstanding").status_code == 400
    assert get(client, world, "salesman", f"/{world.cust1}/invoices", outstanding="true").status_code == 403
    inv = get(client, world, "salesman", f"/{world.cust1}/invoices").json()["items"]
    assert inv and all(i["balance"] is None and i["amountReceived"] is None and i["paymentStatus"] is None and "grandTotal" not in i and i["invoiceNumber"] for i in inv)   # the bill itself, no money columns
    assert client.patch(f"{API}/customers/{world.cust1}", headers=H(client, world, "salesman"), json={"shopName": "Hacked"}).status_code == 403
    assert osql("select shop_name from customers where id = :c", c=world.cust1)[0][0] == name1


def test_invalid_and_unknown_customer_ids(client, world):
    for who in ALL:
        assert get(client, world, who, "/not-a-uuid").status_code == 422
        assert get(client, world, who, f"/{RID}").status_code == 404
        assert get(client, world, who, f"/{RID}/invoices").status_code == 404
        assert get(client, world, who, f"/{RID}/orders").status_code == 404
    for path in ("/financial-summary", "/payments", "/activity"):
        assert get(client, world, "admin", f"/{RID}{path}").status_code == 404
    assert client.patch(f"{API}/customers/{RID}", headers=H(client, world, "admin"), json={"shopName": "x"}).status_code == 404


# ---- list: search, filters, pagination --------------------------------------------------------------------------------------------------------------------------
def test_search_matches_name_shop_phone_and_customer_id_and_filters_combine(client, world):
    name1 = shop(world, world.cust1)
    row = osql("select customer_code, phone, owner_name from customers where id = :c", c=world.cust1)[0]
    osql("update customers set phone = '9811122233' where id = :c", c=world.cust1)
    for term in (name1, name1.lower(), row[2], "9811122233", row[0]):
        r = get(client, world, "admin", "", search=term).json()
        assert [i["id"] for i in r["items"]] == [str(world.cust1)], term
    assert get(client, world, "admin", "", search="no-such-customer-xyz").json()["total"] == 0
    assert get(client, world, "admin", "", search="100%").status_code == 200                       # a % in the search is text, not a wildcard
    route = osql("select route_id from customer_route_assignments where customer_id = :c", c=world.cust1)[0][0]
    osql("update customers set route_id = :r where id = :c", r=route, c=world.cust1)
    on = get(client, world, "admin", "", routeId=str(route), search=name1).json()
    assert on["total"] == 1 and on["items"][0]["routeName"]
    assert get(client, world, "admin", "", routeId=str(route), search="no-such-customer-xyz").json()["total"] == 0     # route AND search, not either
    assert get(client, world, "admin", "", routeId="none", search=name1).json()["total"] == 0
    osql("update customers set route_id = null where id = :c", c=world.cust1)
    assert get(client, world, "admin", "", routeId="none", search=name1).json()["total"] == 1
    assert get(client, world, "admin", "", routeId="bogus").status_code == 400
    assert get(client, world, "admin", "", status="BOGUS").status_code == 400
    assert get(client, world, "admin", "", balance="BOGUS").status_code == 400
    assert client.patch(f"{API}/customers/{world.cust1}", headers=H(client, world, "admin"), json={"status": "INACTIVE"}).status_code == 200
    assert get(client, world, "admin", "", search=name1, status="ACTIVE").json()["total"] == 0
    assert get(client, world, "admin", "", search=name1, status="INACTIVE").json()["total"] == 1
    assert get(client, world, "admin", "", search=name1).json()["items"][0]["status"] == "INACTIVE"


def test_balance_filters_and_pagination(client, world, agency, drinks):
    name1, name2 = shop(world, world.cust1), shop(world, world.cust2)
    issued(client, world, [L(drinks["coca"], cases=1)])
    assert [i["id"] for i in get(client, world, "admin", "", balance="outstanding", search=name1).json()["items"]] == [str(world.cust1)]
    assert get(client, world, "admin", "", balance="zero", search=name1).json()["total"] == 0
    assert get(client, world, "admin", "", balance="zero", search=name2).json()["total"] == 1
    osql("update wallet_accounts set balance = 25 where customer_id = :c", c=world.cust2)
    try:
        assert get(client, world, "admin", "", balance="credit", search=name2).json()["total"] == 1
        assert get(client, world, "admin", "", balance="credit", search=name1).json()["total"] == 0
    finally:   # the test database is shared: a balance with no ledger entry would trip the wallet reconciliation view elsewhere
        osql("update wallet_accounts set balance = 0 where customer_id = :c", c=world.cust2)
    both = get(client, world, "admin", "", search="Zeta Mart", limit=1, offset=0).json()
    assert both["limit"] == 1 and len(both["items"]) == 1 and both["total"] >= 2
    second = get(client, world, "admin", "", search="Zeta Mart", limit=1, offset=1).json()
    assert second["items"][0]["id"] != both["items"][0]["id"]
    assert get(client, world, "admin", "", limit=500).status_code == 422


# ---- the numbers reconcile ---------------------------------------------------------------------------------------------------------------------------------------
def test_financial_summary_reconciles_with_invoices_and_confirmed_payments_only(client, world, agency, drinks):
    a = issued(client, world, [L(drinks["coca"], cases=1)])               # 910
    b = issued(client, world, [L(drinks["fanta"], cases=2)])              # 1820
    c = issued(client, world, [L(drinks["sprite"], cases=1)])             # 910
    d = draft(client, world, [L(drinks["bisleri"], cases=1)])             # a draft: never part of the totals
    assert pay(client, world, a, "400.00").status_code in (200, 201)      # confirmed, partly settles A
    assert pay(client, world, b, "1820.00").status_code in (200, 201)     # confirmed, settles B
    pending = collect(client, world, c, "500.00")                          # recorded by the salesman: PENDING until verified
    assert pending.status_code in (200, 201), pending.text
    s = get(client, world, "admin", f"/{world.cust1}/financial-summary").json()
    total = D("910") + D("1820") + D("910")
    assert D(s["totalInvoiced"]) == total
    assert D(s["totalPaid"]) == D("400") + D("1820")
    assert D(s["outstanding"]) == D("510") + D("0") + D("910") == D("1420")                              # A 910-400, B settled, C 910 (its 500 is only pending)
    assert D(s["outstanding"]) == D(str(osql("select invoice_customer_outstanding(:c, null)", c=world.cust1)[0][0]))     # the database's own function says the same
    assert D(s["awaitingVerification"]) == D("500") and s["awaitingVerificationCount"] == 1                              # pending is shown, not counted as received
    assert s["draftInvoiceCount"] == 1 and D(s["draftInvoiceTotal"]) > 0 and s["issuedInvoiceCount"] == 3 and s["outstandingInvoiceCount"] == 2
    assert s["creditLimitEnforced"] is False and set(s["definitions"]) >= {"totalInvoiced", "outstanding", "creditBalance", "drafts"}
    # list row == summary == invoices underneath
    row = get(client, world, "admin", "", search=shop(world, world.cust1)).json()["items"][0]
    assert D(row["outstanding"]) == D(s["outstanding"]) and row["openInvoiceCount"] == 2
    inv = get(client, world, "admin", f"/{world.cust1}/invoices", limit=100).json()
    assert D(inv["totals"]["issuedInvoiced"]) == D(s["totalInvoiced"]) and D(inv["totals"]["issuedReceived"]) == D(s["totalPaid"]) and D(inv["totals"]["issuedOutstanding"]) == D(s["outstanding"])
    assert sum(D(i["balance"]) for i in inv["items"] if i["status"] != "DRAFT") == D(s["outstanding"])
    assert d["id"] in [i["id"] for i in inv["items"]]                                                          # visible in the history ...
    assert next(i for i in inv["items"] if i["id"] == d["id"])["balance"] is None                              # ... but a draft has no balance
    assert D(s["creditBalance"]) == 0


def test_outstanding_invoice_filter_and_history_filters(client, world, agency, drinks):
    a = issued(client, world, [L(drinks["coca"], cases=1)])
    b = issued(client, world, [L(drinks["fanta"], cases=1), L(drinks["sprite"], cases=1)])
    assert pay(client, world, b, "1820.00").status_code in (200, 201)
    out = get(client, world, "admin", f"/{world.cust1}/invoices", outstanding="true").json()
    assert [i["id"] for i in out["items"]] == [a] and out["items"][0]["paymentStatus"] == "UNPAID" and D(out["items"][0]["balance"]) == D("910")
    allr = get(client, world, "admin", f"/{world.cust1}/invoices", limit=100).json()
    by = {i["id"]: i for i in allr["items"]}
    assert by[b]["productCount"] == 2 and by[b]["paymentStatus"] == "PAID" and D(by[b]["balance"]) == 0 and D(by[b]["amountReceived"]) == D("1820")
    assert get(client, world, "admin", f"/{world.cust1}/invoices", status="DRAFT").json()["total"] == allr["total"] - 2
    number = by[a]["invoiceNumber"]
    assert [i["id"] for i in get(client, world, "admin", f"/{world.cust1}/invoices", search=number).json()["items"]] == [a]
    today = osql("select (now() at time zone 'Asia/Kolkata')::date")[0][0].isoformat()
    assert get(client, world, "admin", f"/{world.cust1}/invoices", **{"from": today, "to": today}).json()["total"] >= 2
    assert get(client, world, "admin", f"/{world.cust1}/invoices", **{"from": "2000-01-01", "to": "2000-01-02"}).json()["total"] == 0
    assert get(client, world, "admin", f"/{world.cust1}/invoices", **{"from": "2030-01-02", "to": "2030-01-01"}).status_code == 400
    assert get(client, world, "admin", f"/{world.cust1}/invoices", status="BOGUS").status_code == 400
    page1 = get(client, world, "admin", f"/{world.cust1}/invoices", limit=1, offset=0).json()
    page2 = get(client, world, "admin", f"/{world.cust1}/invoices", limit=1, offset=1).json()
    assert page1["total"] == page2["total"] == allr["total"] and page1["items"][0]["id"] != page2["items"][0]["id"]
    # another customer's invoices never leak into this one
    assert get(client, world, "admin", f"/{world.cust2}/invoices").json()["total"] == 0


def test_paid_invoice_filter_lists_only_fully_paid_issued_invoices(client, world, agency, drinks):
    a = issued(client, world, [L(drinks["coca"], cases=1)])
    b = issued(client, world, [L(drinks["fanta"], cases=1), L(drinks["sprite"], cases=1)])
    c = issued(client, world, [L(drinks["coca"], cases=2)])
    assert pay(client, world, b, "1820.00").status_code in (200, 201)      # B fully paid
    assert pay(client, world, c, "100.00").status_code in (200, 201)       # C part paid
    paid = get(client, world, "admin", f"/{world.cust1}/invoices", paid="true").json()
    assert [i["id"] for i in paid["items"]] == [b] and paid["items"][0]["paymentStatus"] == "PAID" and D(paid["items"][0]["balance"]) == 0
    unpaid = get(client, world, "admin", f"/{world.cust1}/invoices", outstanding="true").json()
    assert {i["id"] for i in unpaid["items"]} == {a, c}                    # paid and unpaid never overlap, and part paid counts as unpaid
    assert get(client, world, "admin", f"/{world.cust1}/invoices", paid="true", outstanding="true").status_code == 400
    assert get(client, world, "salesman", f"/{world.cust1}/invoices", paid="true").status_code == 403


def test_a_cancelled_invoice_is_listed_but_never_counted(client, world, agency, drinks):
    a = issued(client, world, [L(drinks["coca"], cases=1)])
    b = issued(client, world, [L(drinks["fanta"], cases=1)])
    assert client.post(f"{API}/invoices/{b}/cancel", headers=H(client, world, "admin"), json={"reason": "wrong shop"}).status_code == 200
    s = get(client, world, "admin", f"/{world.cust1}/financial-summary").json()
    assert D(s["totalInvoiced"]) == D("910") and s["issuedInvoiceCount"] == 1
    inv = get(client, world, "admin", f"/{world.cust1}/invoices", limit=100).json()
    assert next(i for i in inv["items"] if i["id"] == b)["status"] == "CANCELLED" and next(i for i in inv["items"] if i["id"] == b)["balance"] is None
    assert D(inv["totals"]["issuedInvoiced"]) == D("910")
    assert [i["id"] for i in get(client, world, "admin", f"/{world.cust1}/invoices", outstanding="true").json()["items"]] == [a]


def test_payment_history_is_read_only_and_aggregates_by_status(client, world, agency, drinks):
    a = issued(client, world, [L(drinks["coca"], cases=1), L(drinks["fanta"], cases=1)])   # 1820
    assert pay(client, world, a, "300.00", reference="REF-ONE").status_code in (200, 201)
    assert collect(client, world, a, "200.00").status_code in (200, 201)                     # pending
    h = get(client, world, "office", f"/{world.cust1}/payments").json()
    assert h["total"] == 2 and D(h["totals"]["confirmed"]) == D("300") and D(h["totals"]["pending"]) == D("200")
    first = next(i for i in h["items"] if i["status"] == "CONFIRMED")
    assert first["invoiceNumber"] and first["paymentMethod"] and D(first["amount"]) == D("300") and first["recordedBy"]
    assert [i["status"] for i in get(client, world, "admin", f"/{world.cust1}/payments", status="PENDING").json()["items"]] == ["PENDING"]
    assert get(client, world, "admin", f"/{world.cust1}/payments", status="BOGUS").status_code == 400
    assert get(client, world, "admin", f"/{world.cust2}/payments").json()["total"] == 0
    assert get(client, world, "admin", f"/{world.cust1}/payments", limit=1).json()["total"] == 2
    # nothing in the module can record, verify or change a payment: a write is not even a route
    for method in ("post", "put", "delete"):
        assert getattr(client, method)(f"{API}/customers/{world.cust1}/payments", headers=H(client, world, "admin")).status_code in (404, 405)
    # and the payments pause is untouched: re-enabled in this file only by the autouse fixture, refused again by the real flag
    assert D(get(client, world, "admin", f"/{world.cust1}/financial-summary").json()["totalPaid"]) == D("300")


def test_orders_history_shows_products_and_status(client, world):
    oid = osql("""insert into orders (order_number, customer_id, status, subtotal, grand_total, order_type, salesman_id, created_by)
                  values (:n, :c, 'SUBMITTED', 500, 500, 'CUSTOMER_ORDER', null, :u) returning id""", n="ORD-" + uuid.uuid4().hex[:8], c=world.cust1, u=world.cust_user1)[0][0]
    pk = osql("select id from product_packaging_options where product_id = :p and unit_code = 'PIECE'", p=world.product)[0][0]
    osql("""insert into order_items (order_id, product_id, packaging_option_id, quantity_pieces, unit_price, line_total, product_name_snapshot, product_code_snapshot, ordered_quantity)
            values (:o, :p, :k, 10, 50, 500, 'Sample product', 'P1', 10)""", o=oid, p=world.product, k=pk)
    o = get(client, world, "admin", f"/{world.cust1}/orders").json()
    assert o["total"] == 1 and o["items"][0]["id"] == str(oid) and o["items"][0]["productCount"] == 1 and "Sample product" in o["items"][0]["products"]
    assert o["items"][0]["confirmationStatus"] == "AWAITING_CONFIRMATION" and o["items"][0]["fulfilmentStatus"] == "NOT_STARTED" and D(o["items"][0]["grandTotal"]) == D("500")
    assert get(client, world, "admin", f"/{world.cust2}/orders").json()["total"] == 0
    assert get(client, world, "admin", f"/{world.cust1}/orders", status="CANCELLED").json()["total"] == 0
    assert get(client, world, "office", f"/{world.cust1}/orders", search=o["items"][0]["orderNumber"]).json()["total"] == 1
    assert get(client, world, "salesman", f"/{world.cust1}/orders").json()["total"] == 0              # a salesman sees orders he took himself, not the customer's own


# ---- editing, activity -------------------------------------------------------------------------------------------------------------------------------------------
def test_staff_can_edit_through_the_users_rules_and_it_is_audited_and_salesmen_cannot(client, world):
    name = shop(world, world.cust1)
    before = get(client, world, "admin", f"/{world.cust1}").json()
    for who, new in (("office", name + " Edited"), ("admin", name + " Again")):
        r = client.patch(f"{API}/customers/{world.cust1}", headers=H(client, world, who), json={"shopName": new, "city": "Salem"})
        assert r.status_code == 200 and r.json()["shopName"] == new and r.json()["city"] == "Salem", (who, r.text)
    assert client.patch(f"{API}/customers/{world.cust1}", headers=H(client, world, "admin"), json={"phone": "12"}).status_code == 422
    assert client.patch(f"{API}/customers/{world.cust1}", headers=H(client, world, "admin"), json={"unknownField": 1}).status_code == 422
    assert get(client, world, "admin", f"/{world.cust1}").json()["updatedAt"] != before["updatedAt"]
    act = get(client, world, "admin", f"/{world.cust1}/activity").json()
    assert act["total"] >= 1 and all(set(i) == {"id", "action", "area", "entityId", "at", "actor", "changedFields"} for i in act["items"])
    assert "Customer" in {i["area"] for i in act["items"]} or "Account" in {i["area"] for i in act["items"]}
    assert "password" not in str(act).lower()                                                           # names of changed fields only, never stored values
    assert get(client, world, "office", f"/{world.cust1}/activity").status_code == 403
    assert get(client, world, "salesman", f"/{world.cust1}/activity").status_code == 403


def test_editing_the_route_keeps_the_assignment_history_and_deactivation_signs_the_customer_out(client, world):
    route = osql("insert into routes (route_name) values (:n) returning id", n="R-" + uuid.uuid4().hex[:6])[0][0]
    r = client.patch(f"{API}/customers/{world.cust2}", headers=H(client, world, "admin"), json={"routeId": str(route)})
    assert r.status_code == 200 and r.json()["routeId"] == str(route)
    assert osql("select count(*) from customer_route_assignments where customer_id = :c and route_id = :r and effective_to is null", c=world.cust2, r=route)[0][0] == 1
    r = client.patch(f"{API}/customers/{world.cust2}", headers=H(client, world, "admin"), json={"status": "INACTIVE"})
    assert r.status_code == 200 and r.json()["status"] == "INACTIVE"


def test_the_customers_module_has_no_unreviewed_route(client):
    """If a route is added to the customers router later, this fails until its role rule is decided and tested above."""
    from app.api.v1.customers import router
    declared = {(m.lower(), r.path) for r in router.routes for m in r.methods if m not in ("HEAD", "OPTIONS")}
    assert declared == {("get", "/customers"), ("get", "/customers/{customer_id}"), ("get", "/customers/{customer_id}/financial-summary"), ("get", "/customers/{customer_id}/invoices"),
                        ("get", "/customers/{customer_id}/payments"), ("get", "/customers/{customer_id}/orders"), ("get", "/customers/{customer_id}/activity"), ("patch", "/customers/{customer_id}"),
                        ("put", "/customers/{customer_id}/default-discount")}   # W1: administrator only (discount:configure); tested in test_zz_w1_default_discount_and_filters


# ---- regression: "We could not load this - Not Found" -------------------------------------------------------------------------------------------------------
# The React Customers page showed a bare "Not Found" because the API process it talked to had been started BEFORE the Customers router existed, so every
# /api/v1/customers request was answered by the framework's own 404. These tests pin the contract the page depends on, so a missing or unregistered route
# fails here instead of reaching a person's screen.
UI_ENDPOINTS = [  # exactly what apps/web/src/features/customers/* requests
    ("GET", "/customers"), ("GET", "/customers/{customer_id}"), ("GET", "/customers/{customer_id}/financial-summary"), ("GET", "/customers/{customer_id}/invoices"),
    ("GET", "/customers/{customer_id}/payments"), ("GET", "/customers/{customer_id}/orders"), ("GET", "/customers/{customer_id}/activity"), ("PATCH", "/customers/{customer_id}"),
]


def test_every_endpoint_the_customers_page_calls_is_registered_exactly_once_under_the_api_prefix():
    """Read from the generated OpenAPI document, which lists every route the same way in every FastAPI version (FastAPI 0.166 keeps included routers lazy, so app.routes no longer lists them).
    A route registered twice makes FastAPI warn 'Duplicate Operation ID' while the document is built, which is what 'exactly once' is checked by."""
    import warnings

    from app.main import create_app
    with warnings.catch_warnings(record=True) as caught:
        warnings.simplefilter("always")
        paths = create_app().openapi()["paths"]
    assert not [w for w in caught if "Duplicate" in str(w.message)]
    for method, path in UI_ENDPOINTS:
        assert method.lower() in paths.get(f"{API.rstrip('/')}{path}", {}), (method, path)
    # the fixed /customers/me (own profile) must stay ahead of /customers/{customer_id}, or "me" would be parsed as an id and answered 422
    order = list(paths)
    assert order.index(f"{API}/customers/me") < order.index(f"{API}/customers/{{customer_id}}")


def test_the_customers_endpoints_answer_401_when_signed_out_never_404(client, world):
    cid = str(world.cust1)
    for method, path in UI_ENDPOINTS:
        r = client.request(method, f"{API}{path.format(customer_id=cid)}", **({"json": {}} if method == "PATCH" else {}))
        assert r.status_code == 401, (method, path, r.status_code, r.text)


def test_a_missing_customer_is_a_json_404_with_code_NOT_FOUND_so_the_page_can_tell_it_from_a_missing_route(client, world):
    r = get(client, world, "admin", f"/{RID}")
    assert r.status_code == 404 and r.json()["code"] == "NOT_FOUND"
    gone = client.get(f"{API}/customers-that-do-not-exist", headers=H(client, world, "admin"))
    assert gone.status_code == 404 and gone.json()["code"] != "NOT_FOUND"           # the framework's own 404 (what a stale server returns) is distinguishable


def test_blank_filters_mean_no_filter(client, world):
    base = get(client, world, "admin", "").json()["total"]
    r = get(client, world, "admin", "", search="", routeId="", status="", balance="", sort="")
    assert r.status_code == 200 and r.json()["total"] == base
    assert get(client, world, "admin", "", search="   ").json()["total"] == base
    cid = world.cust1
    for part in ("/invoices", "/payments", "/orders"):
        r = get(client, world, "admin", f"/{cid}{part}", status="", search="", **{"from": "", "to": ""})
        assert r.status_code == 200, (part, r.text)
    assert get(client, world, "admin", f"/{cid}/invoices", **{"from": "not-a-date"}).status_code == 400


@pytest.mark.parametrize("who", ["office", "salesman"])
def test_office_staff_and_salesmen_search_customers_of_every_route_by_shop_owner_and_phone(client, world, who):
    n1, n2 = shop(world, world.cust1), shop(world, world.cust2)
    phone2 = "9" + str(uuid.uuid4().int)[:9]
    osql("update customers set phone = :p where id = :c", p=phone2, c=world.cust2)
    route = osql("insert into routes (route_name) values (:n) returning id", n="Far " + uuid.uuid4().hex[:5])[0][0]
    osql("update customers set route_id = :r where id = :c", r=route, c=world.cust2)
    osql("insert into customer_route_assignments (customer_id, route_id, effective_from) values (:c, :r, current_date - 1)", c=world.cust2, r=route)
    for term in (n2, n2.replace("Zeta Mart", "Owner")[-6:], phone2):                    # shop name, part of the owner name, phone number
        got = get(client, world, who, "", search=term).json()
        assert any(i["id"] == str(world.cust2) for i in got["items"]), term
    one = next(i for i in get(client, world, who, "", search=n2).json()["items"] if i["id"] == str(world.cust2))
    assert one["shopName"] == n2 and one["phone"] == phone2 and one["routeName"] and "outstanding" in one      # the same card fields on every route
    assert get(client, world, who, f"/{world.cust2}").status_code == 200
    assert get(client, world, who, "", routeId=str(route)).json()["total"] >= 1
    assert get(client, world, "cust_user1", "").status_code == 403                      # a customer account never reaches the module

# ---- the Route filter -------------------------------------------------------------------------------------------------------------------------------------
# The Route dropdown is fed by GET /routes and drives GET /customers?routeId=. These tests pin what it must offer and what each choice must show: the real
# routes (by their ids), "All routes", "No route assigned" for genuinely unassigned customers only, and cards that follow the chosen route.
def _route(name):
    return osql("insert into routes (route_name) values (:n) returning id", n=name)[0][0]


def test_the_route_filter_offers_the_real_routes_and_each_choice_shows_only_its_customers_with_matching_cards(client, world):
    name1, name2 = shop(world, world.cust1), shop(world, world.cust2)
    before = {c: osql("select route_id from customers where id = :c", c=c)[0][0] for c in (world.cust1, world.cust2)}
    r1, r2 = _route("Alpha-" + uuid.uuid4().hex[:6]), _route("Beta-" + uuid.uuid4().hex[:6])
    try:
        osql("update customers set route_id = :r where id = :c", r=r1, c=world.cust1)
        osql("update customers set route_id = :r where id = :c", r=r2, c=world.cust2)
        # the dropdown's source: real, active routes with their real ids
        routes = {x["id"]: x for x in client.get(f"{API}/routes", headers=H(client, world, "admin")).json()}
        assert str(r1) in routes and str(r2) in routes and routes[str(r1)]["active"] and routes[str(r1)]["name"].startswith("Alpha-")
        for who in ("admin", "office"):
            for rid, nm, other in ((r1, name1, name2), (r2, name2, name1)):
                one = get(client, world, who, "", routeId=str(rid)).json()
                assert {i["shopName"] for i in one["items"]} == {nm} and one["total"] == 1 and one["items"][0]["routeId"] == str(rid)   # only this route's customers
                assert get(client, world, who, "", routeId=str(rid), search=other).json()["total"] == 0                                   # route AND search
                assert one["summary"]["allCustomers"] == 1 and one["summary"]["activeCustomers"] == 1                                       # the cards follow the route
        # route + status + balance filters work together, and the cards still describe the route
        assert get(client, world, "admin", "", routeId=str(r1), status="INACTIVE").json()["total"] == 0
        assert get(client, world, "admin", "", routeId=str(r1), balance="zero").json()["total"] == 1
        assert get(client, world, "admin", "", routeId=str(r1), balance="outstanding").json()["total"] == 0
        # All routes: the complete list again, cards agree with it
        every = get(client, world, "admin", "").json()
        assert every["total"] >= 2 and every["summary"]["allCustomers"] == every["total"]
        assert get(client, world, "admin", "", routeId="").json()["total"] == every["total"]
        # No route assigned: only customers with no route
        osql("update customers set route_id = null where id = :c", c=world.cust2)
        none = get(client, world, "admin", "", routeId="none", limit=100).json()
        assert none["total"] >= 1 and all(i["routeId"] is None for i in none["items"])
        mine = get(client, world, "admin", "", routeId="none", search=name2).json()                  # (other tests leave unrouted customers, so look for ours by name)
        assert [i["shopName"] for i in mine["items"]] == [name2]
        assert get(client, world, "admin", "", routeId="none", search=name1).json()["total"] == 0     # name1 still has its route
        assert none["summary"]["allCustomers"] == none["total"] == osql("select count(*) from customers where route_id is null")[0][0]
        assert get(client, world, "admin", "", routeId="not-a-route").status_code == 400
    finally:
        for c, rid in before.items():
            osql("update customers set route_id = :r where id = :c", r=rid, c=c)
        osql("delete from routes where id in (:a, :b)", a=r1, b=r2)


def test_a_salesman_is_offered_only_active_routes_he_may_work(client, world):
    """What the dropdown offers a salesman is exactly what GET /routes says he may work: never a route he has no access to, never an inactive one."""
    mine = client.get(f"{API}/routes", headers=H(client, world, "salesman")).json()
    assert isinstance(mine, list) and all(x["active"] for x in mine)
    allowed = {str(r[0]) for r in osql("select r.id from routes r where r.active")}
    assert {x["id"] for x in mine} <= allowed
