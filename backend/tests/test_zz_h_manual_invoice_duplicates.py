"""H: a MANUAL invoice can be created once per idempotency key and issued once, even when the same requests arrive together. Test database only."""
import uuid
from concurrent.futures import ThreadPoolExecutor

from tests.conftest import osql
from tests.test_invoices import API, H, L, agency, drinks  # noqa: F401  (fixtures)


def _create(client, world, lines, key, who="office"):
    return client.post(f"{API}/invoices", headers={**H(client, world, who), "Idempotency-Key": key}, json={"customerId": str(world.cust1), "lines": lines})


def test_concurrent_creates_with_one_key_make_one_draft_and_a_repeat_with_another_body_returns_the_same_draft(client, world, agency, drinks):
    lines = [L(drinks["coca"], cases=1)]
    key = "dup-" + uuid.uuid4().hex
    h = H(client, world, "office")
    with ThreadPoolExecutor(5) as ex:
        res = list(ex.map(lambda _: client.post(f"{API}/invoices", headers={**h, "Idempotency-Key": key}, json={"customerId": str(world.cust1), "lines": lines}), range(5)))
    assert all(r.status_code in (200, 201) for r in res), [(r.status_code, r.text[:100]) for r in res]
    assert len({r.json()["id"] for r in res}) == 1
    assert osql("select count(*) from invoices where idempotency_key = :k", k=key)[0][0] == 1
    other = _create(client, world, [L(drinks["fanta"], cases=2)], key)
    # documented behaviour: repeating a key returns the SAME draft and ignores the new body (unlike orders there is no body comparison); what matters here is that it is never a second invoice
    assert other.status_code == 200 and other.json()["id"] == res[0].json()["id"]
    assert osql("select count(*) from invoices where idempotency_key = :k", k=key)[0][0] == 1


def test_concurrent_issues_of_one_manual_draft_issue_it_once_with_one_number(client, world, agency, drinks):
    d = _create(client, world, [L(drinks["coca"], cases=1), L(drinks["fanta"], cases=1, rate="800")], "dup-" + uuid.uuid4().hex).json()
    iid = d["id"]
    h = {w: H(client, world, w) for w in ("office", "admin")}
    with ThreadPoolExecutor(6) as ex:
        res = list(ex.map(lambda w: client.post(f"{API}/invoices/{iid}/issue", headers=h[w]), ["office", "admin"] * 3))
    codes = sorted(r.status_code for r in res)
    assert codes.count(200) >= 1 and set(codes) <= {200, 409}, codes
    row = osql("select status, invoice_number, source_type, order_id is null from invoices where id = :i", i=iid)[0]
    assert row[0] == "ISSUED" and row[1] and row[2] == "MANUAL" and row[3] is True
    assert osql("select count(*) from audit_logs where action = 'invoice.issued' and entity_id = :i", i=iid)[0][0] == 1       # issued exactly once
    assert osql("select count(*) from invoices where invoice_number = :n", n=row[1])[0][0] == 1
    assert osql("select count(*) from invoice_versions where invoice_id = :i", i=iid)[0][0] == 1
    assert client.post(f"{API}/invoices/{iid}/issue", headers=h["office"]).status_code in (200, 409)                         # a late retry changes nothing
    assert osql("select count(*) from audit_logs where action = 'invoice.issued' and entity_id = :i", i=iid)[0][0] == 1
