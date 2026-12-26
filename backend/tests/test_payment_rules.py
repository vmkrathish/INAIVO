"""The Settings switches for UPI reference and office verification (V6)."""
from decimal import Decimal

from tests.conftest import hdr, login
from tests.test_deliveries_phase1 import two  # noqa: F401
from tests.test_delivery_collection import complete, mine, total_of  # noqa: F401
from tests.test_delivery_collection import osql
from tests.test_payments_phase1 import API, L, agency, drinks, issued  # noqa: F401  (fixtures)


def H(client, world, who):
    return hdr(login(client, world.users[who])["accessToken"])


def put(client, world, **values):
    r = client.put(f"{API}/settings", headers=H(client, world, "admin"), json={"values": {f"payments.{k}": v for k, v in values.items()}})
    assert r.status_code == 200, r.text


def test_switches_change_what_the_database_accepts(client, world, agency, drinks):
    rules = f"{API}/payments/rules"
    assert client.get(rules, headers=H(client, world, "salesman")).json() == {"upiReferenceRequired": False, "officeVerificationRequired": True}
    inv = issued(client, world, [L(drinks["coca"], cases=1)])
    url = f"{API}/invoices/{inv}/payments"
    try:
        put(client, world, upi_reference_required=True)
        r = client.post(url, headers=H(client, world, "admin"), json={"amount": "1.00", "method": "UPI"})
        assert r.status_code >= 400 and "UPI" in r.text, r.text
        put(client, world, upi_reference_required=False)
        r = client.post(url, headers=H(client, world, "admin"), json={"amount": "1.00", "method": "UPI"})
        assert r.status_code < 300, r.text
        assert client.get(rules, headers=H(client, world, "admin")).json()["upiReferenceRequired"] is False
    finally:
        osql("delete from app_settings where setting_key like 'payments.%'")


def test_salesman_collection_follows_both_switches(client, world, mine):  # noqa: F811
    did, inv = mine["dA"], mine["A"]["id"]
    total = str(total_of(inv))
    try:
        put(client, world, upi_reference_required=True, office_verification_required=False)
        r = complete(client, world, "salesman", did, total, "UPI")
        assert r.status_code >= 400 and "UPI" in r.text, r.text                      # no ID: nothing is delivered or collected
        r = complete(client, world, "salesman", did, total, "UPI", "UPI123456789")
        assert r.status_code == 201, r.text
        c = r.json()["collection"]
        assert Decimal(c["pendingTotal"]) == 0 and Decimal(c["paidTotal"]) == total_of(inv)   # counted at once, no office step
        assert c["paymentStatus"] == "PAID"
    finally:
        osql("delete from app_settings where setting_key like 'payments.%'")
