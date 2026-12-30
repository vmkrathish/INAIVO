"""X5: UPI / non-cash is never more than what is still to be paid; cash may be more, and the reports say where the extra went."""
from decimal import Decimal

from tests.test_payment_rules import H
from tests.test_dispatch import shop
from tests.test_payments_phase1 import API, L, agency, drinks, issued  # noqa: F401  (fixtures)
from tests.test_zz_line_sales import body, post, route_of, setup
from tests.test_zz_p1_order_preparation_db import flow_on  # noqa: F401


def payable(client, world, inv, who="admin"):
    r = client.get(f"{API}/invoices/{inv}/payable", headers=H(client, world, who))
    assert r.status_code == 200, r.text
    return r.json()


def test_upi_is_exact_and_extra_cash_is_shown_in_the_reports(client, world, agency, drinks):  # noqa: F811
    inv = issued(client, world, [L(drinks["coca"], cases=1)])
    url = f"{API}/invoices/{inv}/payments"
    owed = Decimal(payable(client, world, inv)["payable"])
    assert owed > 0
    for method in ("UPI", "OTHER"):
        r = client.post(url, headers=H(client, world, "admin"), json={"amount": str(owed + Decimal("0.01")), "method": method})
        assert r.status_code == 409 and "cannot be more than" in r.text, r.text
    before = client.get(f"{API}/payments/daily", headers=H(client, world, "admin")).json()["totals"]
    r = client.post(url, headers=H(client, world, "admin"), json={"amount": str(owed + Decimal("25.00")), "method": "CASH"})
    assert r.status_code == 201, r.text
    after = client.get(f"{API}/payments/daily", headers=H(client, world, "admin")).json()["totals"]
    assert Decimal(after["extraWallet"]) - Decimal(before["extraWallet"]) == Decimal("25.00")   # nothing else was owed
    assert Decimal(payable(client, world, inv)["payable"]) == 0
    sheet = client.get(f"{API}/payments/day-sheet", headers=H(client, world, "admin"))
    assert sheet.status_code == 200, sheet.text
    assert Decimal(sheet.json()["totals"]["extraWallet"]) >= Decimal("25.00")


def test_payable_is_not_shown_to_a_customer(client, world, agency, drinks):  # noqa: F811
    inv = issued(client, world, [L(drinks["coca"], cases=1)])
    assert client.get(f"{API}/invoices/{inv}/payable", headers=H(client, world, "cust_user1")).status_code == 403


def test_line_bill_takes_extra_cash_but_never_extra_upi(client, world, agency, flow_on):  # noqa: F811
    product, _ = setup(world)
    cust = shop(world, "Wallet Shop", route_of(world), "9000000088")
    over = {**body(world, product, 12, 500, customer=cust), "method": "UPI"}                  # the bill is 480
    assert post(client, world, over, "cap-line-upi-1").status_code in (400, 409)
    r = post(client, world, body(world, product, 12, 500, customer=cust), "cap-line-cash-1")
    assert r.status_code == 201, r.text
    sale = r.json()
    assert Decimal(str(sale["extra"])) == Decimal("20") and Decimal(str(sale["credit"])) == 0
