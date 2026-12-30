"""V9: money for a bill is entered once while the office has not checked it; the day sheet adds up. Local disposable database only."""
from tests.conftest import osql
from tests.test_deliveries_phase1 import two  # noqa: F401  (fixture)
from tests.test_delivery_collection import complete, mine  # noqa: F401
from tests.test_dispatch import bill, shop, stock_total  # noqa: F401
from tests.test_inventory import H
from tests.test_invoices import agency  # noqa: F401

API = "/api/v1"


def _invoice_of(delivery_id):
    return osql("select invoice_id from deliveries where id = :i", i=delivery_id)[0][0]


def _count(invoice_id):
    return osql("select count(*) from payments where context_invoice_id = :i", i=invoice_id)[0][0]


def test_no_second_entry_while_money_waits_for_the_office(client, world, mine):
    assert complete(client, world, "salesman", mine["dA"], "60", "CASH").status_code == 201
    inv = _invoice_of(mine["dA"])
    office = client.post(f"{API}/invoices/{inv}/payments", headers=H(client, world, "office"), json={"amount": "60", "method": "CASH"})
    again = client.post(f"{API}/invoices/{inv}/collections", headers=H(client, world, "salesman") | {"Idempotency-Key": "second-try-000001"}, json={"amount": "10", "method": "CASH"})
    assert office.status_code == 409 and again.status_code == 409, (office.text, again.text)
    assert "already entered" in office.text and _count(inv) == 1
    seen = client.get(f"{API}/invoices/{inv}", headers=H(client, world, "salesman")).json()
    assert seen["moneyWaiting"] is True   # the salesman's screen hides the button from this, even without balances
    pay = osql("select id from payments where context_invoice_id = :i", i=inv)[0][0]
    sheet = client.get(f"{API}/payments/day-sheet", headers=H(client, world, "office"))
    assert sheet.status_code == 200, sheet.text
    body = sheet.json()
    for row in body["shops"] + [body["totals"]]:
        assert round(float(row["previous"]) + float(row["bill"]) - float(row["received"]), 2) == float(row["balance"]), row
    assert float(body["totals"]["waiting"]) >= 60
    assert client.get(f"{API}/payments/day-sheet", headers=H(client, world, "salesman")).status_code == 403
    # once the office has checked it, the rest of the bill can be taken
    assert client.post(f"{API}/payments/{pay}/verify", headers=H(client, world, "office")).status_code == 200
    if float(osql("select v.grand_total from invoices i join invoice_versions v on v.id = i.current_version_id where i.id = :i", i=inv)[0][0]) > 60:
        rest = client.post(f"{API}/invoices/{inv}/payments", headers=H(client, world, "office"), json={"amount": "1", "method": "CASH"})
        assert rest.status_code in (200, 201), rest.text


def test_the_day_sheet_lists_each_bill_with_what_is_left_on_it(client, world):
    sheet = client.get(f"{API}/payments/day-sheet", headers=H(client, world, "office"))
    assert sheet.status_code == 200, sheet.text
    for shop in sheet.json()["shops"]:
        for bill in shop["bills"]:
            assert set(bill) == {"number", "amount", "paid", "due"}
            assert float(bill["due"]) == max(float(bill["amount"]) - float(bill["paid"]), 0)
