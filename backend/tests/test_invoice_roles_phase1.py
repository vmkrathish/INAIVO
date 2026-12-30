"""Phase 1 correction - what each role receives from the invoice endpoints. A salesman must be able to open the invoice he collects against (the document's own totals and
tax lines), but never the agency's bank account, prices behind the retailer rate, credit figures or customer balances; the other three roles are unchanged.
Test database only."""
import json

from app.security.redact import redact_body
from tests.test_invoices import API, H, L, agency, drinks, fake  # noqa: F401  (fixtures)
from tests.test_payments_phase1 import collect, issued

DOCUMENT = ("subtotal", "grandTotal")
LINE = ("lineTotal", "taxRate", "hsnCode")
BANK = ("bankName", "bankAccountNumber", "bankIfsc")
STILL_HIDDEN = ("pieceMrp", "caseMrp", "pendingPrice", "creditLimit", "taxAmount", "price", "mrp", "balanceDue", "invoiceAmount", "totalAmount")


def _walk(o):
    if isinstance(o, dict):
        for k, v in o.items():
            yield k, v
            yield from _walk(v)
    elif isinstance(o, list):
        for v in o:
            yield from _walk(v)


def _keys(o):
    return {k for k, _ in _walk(o)}


def test_a_salesman_receives_the_invoice_document_totals_and_tax_lines(client, world, agency, drinks):
    i = issued(client, world, [L(drinks["coca"], cases=1)])
    d = client.get(f"{API}/invoices/{i}", headers=H(client, world, "salesman")).json()
    assert all(k in d for k in DOCUMENT) and d["grandTotal"] is not None
    assert d["lines"] and all(k in d["lines"][0] for k in LINE)
    assert client.get(f"{API}/invoices", headers=H(client, world, "salesman")).json()["items"][0]["grandTotal"] is not None


def test_a_salesman_still_never_receives_bank_details_prices_credit_or_balances(client, world, agency, drinks):
    i = issued(client, world, [L(drinks["coca"], cases=1)])
    d = client.get(f"{API}/invoices/{i}", headers=H(client, world, "salesman")).json()
    assert not _keys(d["agency"]) & set(BANK)
    assert not _keys(d) & set(STILL_HIDDEN)
    assert all(d[k] is None for k in ("previousOutstanding", "totalPayable", "remainingBalance", "receivedOnInvoice", "pendingOnInvoice"))
    assert "payments" in d and d["payments"] == []                   # no payment history is shown to a salesman


def test_office_admin_and_customer_responses_are_unchanged(client, world, agency, drinks):
    i = issued(client, world, [L(drinks["coca"], cases=1)])
    for who in ("admin", "office", "cust_user1"):
        d = client.get(f"{API}/invoices/{i}", headers=H(client, world, who)).json()
        assert all(k in d for k in DOCUMENT) and all(k in d["lines"][0] for k in LINE), who
        assert set(BANK) <= _keys(d["agency"]), who                  # the printed bill carries the bank account for these three
        assert client.get(f"{API}/invoices", headers=H(client, world, who)).json()["items"][0]["grandTotal"] is not None
    staff = client.get(f"{API}/invoices/{i}", headers=H(client, world, "office")).json()
    assert staff["previousOutstanding"] is not None and staff["pendingOnInvoice"] is not None


def test_the_release_is_by_path_only_and_other_salesman_endpoints_stay_redacted(client, world, agency, drinks):
    body = json.dumps({"items": [{"grandTotal": "5", "subtotal": "4", "lineTotal": "3", "taxRate": "5", "hsnCode": "2202", "pieceMrp": "9", "creditLimit": "100000", "amount": "7"}]}).encode()
    on = lambda path: json.loads(redact_body(body, path))["items"][0]    # noqa: E731
    assert set(on("/api/v1/invoices/abc")) == {"grandTotal", "subtotal", "lineTotal", "taxRate", "hsnCode"}
    assert set(on("/api/v1/invoices")) == {"grandTotal", "subtotal", "lineTotal", "taxRate", "hsnCode"}
    assert set(on("/api/v1/payments/abc")) == {"amount"}
    for other in ("/api/v1/orders/abc", "/api/v1/products", "/api/v1/customers/abc", "/api/v1/dashboard", "/api/v1/invoices/abc/payments", "/api/v1/invoices/abc/share"):
        assert on(other) == {}, other


def test_a_salesman_can_open_the_invoice_but_cannot_record_a_collection_while_payments_is_paused(client, world, agency, drinks, monkeypatch):
    monkeypatch.setattr("app.api.v1.payments.PAYMENTS_PAUSED", True)
    i = issued(client, world, [L(drinks["coca"], cases=1)])
    d = client.get(f"{API}/invoices/{i}", headers=H(client, world, "salesman")).json()
    assert d["outstanding"] is not None and d["displayStatus"] == "ISSUED"
    r = collect(client, world, i, "100")
    assert r.status_code == 403 and r.json().get("code") == "PAYMENTS_PAUSED"   # Payments is paused; the implementation and migration 0043 are untouched


def test_a_salesman_cannot_open_an_invoice_of_a_customer_that_is_not_his(client, world, agency, drinks):
    i = issued(client, world, [L(drinks["coca"], cases=1)], customer=world.cust2)
    assert client.get(f"{API}/invoices/{i}", headers=H(client, world, "salesman")).status_code in (403, 404)
    assert collect(client, world, i, "10").status_code in (403, 404)
