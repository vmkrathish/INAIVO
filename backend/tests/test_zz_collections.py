"""V3_collections: extra money becomes the shop's credit and pays the next bill; salesman notice on dispatch; daily cash/UPI report."""
from decimal import Decimal

from tests.conftest import osql
from tests.test_deliveries_phase1 import get, key, two  # noqa: F401  (two is a fixture)
from tests.test_delivery_collection import complete, mine, total_of, verify  # noqa: F401
from tests.test_dispatch import bill, shop  # noqa: F401
from tests.test_invoices import L, agency  # noqa: F401
from tests.test_phase2 import API, H

D = Decimal


def paid(invoice_id) -> Decimal:
    return D(str(osql("select paid_total from v_invoice_payment_summary where invoice_id = :i", i=invoice_id)[0][0]))


def advance(customer_id) -> Decimal:
    return D(str(osql("select customer_advance(:c)", c=customer_id)[0][0]))


def test_extra_money_pays_older_bills_first_and_the_rest_becomes_credit(client, world, mine):
    a, total = mine["A"], total_of(mine["A"]["id"])
    r = complete(client, world, "salesman", mine["dA"], str(total + 5), "CASH")
    assert r.status_code == 201, r.text
    c = r.json()["collection"]
    assert D(c["position"]["awaitingOffice"]) == total + 5 and D(c["position"]["credit"]) == 0 and D(c["position"]["thisBillDue"]) == total
    assert advance(mine["cust_a"]) == 0                               # nothing counts until the office confirms
    verify(client, world, c["payments"][0]["id"])
    assert paid(a["id"]) == total and advance(mine["cust_a"]) == 5
    c2 = get(client, world, "office", mine["dA"]).json()["collection"]
    assert D(c2["position"]["credit"]) == 5 and D(c2["position"]["thisBillDue"]) == 0 and D(c2["position"]["olderDue"]) == 0


def test_credit_is_taken_from_the_next_bill(client, world, mine, agency):
    cust = mine["cust_a"]; total = total_of(mine["A"]["id"])
    d = complete(client, world, "salesman", mine["dA"], str(total + 5), "UPI", "UPI1234567890").json()
    verify(client, world, d["collection"]["payments"][0]["id"])
    product = osql("select product_id from invoice_items it join invoices i on i.current_version_id = it.invoice_version_id where i.id = :i limit 1", i=mine["A"]["id"])[0][0]
    nxt = bill(client, world, cust, [L(str(product), cases=1)])
    assert paid(nxt["id"]) == 5 and advance(cust) == 0
    assert D(str(osql("select grand_total from invoice_versions v join invoices i on i.current_version_id = v.id where i.id = :i", i=nxt["id"])[0][0])) - paid(nxt["id"]) > 0
    # a bill paid only from credit can still be cancelled, and the credit comes back
    r = client.post(f"{API}/invoices/{nxt['id']}/cancel", headers=H(client, world, "admin"), json={"reason": "wrong bill"})
    assert r.status_code == 200, r.text
    assert advance(cust) == 5


def test_the_same_upi_id_cannot_be_recorded_twice_and_a_retry_still_replays(client, world, mine):
    k = key()
    assert complete(client, world, "salesman", mine["dA"], "10", "UPI", "UPI9999999999", k=k).status_code == 201
    assert complete(client, world, "salesman", mine["dA"], "10", "UPI", "UPI9999999999", k=k).status_code in (200, 201)
    r = client.post(f"{API}/invoices/{mine['B']['id']}/collections", headers={**H(client, world, "salesman"), "Idempotency-Key": key()},
                    json={"amount": "10", "method": "UPI", "reference": "upi9999999999"})
    assert r.status_code == 409 and "already recorded" in r.text, r.text


def test_daily_report_splits_cash_and_upi(client, world, mine):
    def totals(who):
        r = client.get(f"{API}/payments/daily", headers=H(client, world, who))
        assert r.status_code == 200, r.text
        return r.json()
    before = {k: D(v) for k, v in totals("office")["totals"].items()}
    assert complete(client, world, "salesman", mine["dA"], "100", "CASH").status_code == 201
    assert complete(client, world, "salesman", mine["dB"], "40.50", "UPI", "UPI5555555555").status_code == 201
    after = totals("office")
    diff = {k: D(v) - before[k] for k, v in after["totals"].items()}
    assert (diff["cash"], diff["upi"], diff["total"], diff["waiting"]) == (100, D("40.50"), D("140.50"), D("140.50"))
    assert "UPI5555555555" in [p["reference"] for c in totals("salesman")["collectors"] for p in c["payments"]]
    assert client.get(f"{API}/payments/daily", headers=H(client, world, "cust_user1")).status_code == 403


def test_the_salesman_is_notified_of_his_dispatch(client, world, mine):
    rows = osql("select title, body from notifications where notification_type = 'DISPATCH_ASSIGNED' and recipient_user_id = :u", u=world.salesman)
    assert rows and "to deliver" in rows[0][0] and rows[0][1].startswith("Amount to collect: Rs ")
