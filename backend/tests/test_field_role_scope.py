"""While Payments is paused the field role (Salesman) has no payment API at all, and a Salesman's Deliveries stay inside his own assignment with no office-only operation."""
import uuid

from tests.conftest import _phone, osql
from tests.test_deliveries_phase1 import get, record, two  # noqa: F401  (two is a fixture)
from tests.test_invoices import agency  # noqa: F401  (agency is a fixture)
from tests.test_phase2 import API, H

RID = "00000000-0000-4000-8000-000000000001"


def _payment_calls():
    """EVERY route of the payments router, with plausible bodies: the refusal must come before any validation or lookup."""
    reason = {"reason": "not allowed for salesman"}
    return [
        ("get", "/payments", None), ("get", "/payments/counts", None), ("get", "/payments/daily", None), ("get", "/payments/day-sheet", None), ("get", "/payments/reversals", None), ("get", f"/payments/{RID}", None), ("get", "/payments/rules", None),
        ("post", f"/invoices/{RID}/collections", {"amount": 1, "method": "CASH"}),
        ("post", f"/payments/{RID}/submit", None), ("post", f"/payments/{RID}/cancel", {}), ("patch", f"/payments/{RID}/reference", {"reference": "x"}),
        ("post", f"/payments/{RID}/verify", None), ("post", f"/payments/{RID}/reject", reason), ("post", f"/payments/{RID}/flag", reason),
        ("post", f"/payments/{RID}/reversal-request", reason), ("post", f"/payments/{RID}/reverse", reason), ("post", f"/payments/reversals/{RID}/decline", reason),
    ]


def test_every_payment_route_is_covered_by_the_list():
    """If a payment endpoint is added later this fails until the pause guard (a router-level dependency) is confirmed for it."""
    from app.api.v1.payments import router
    declared = {(m.lower(), r.path) for r in router.routes for m in r.methods if m not in ("HEAD", "OPTIONS")}
    tested = {(m, p.replace(RID, "{payment_id}").replace("/invoices/{payment_id}", "/invoices/{invoice_id}")) for m, p, _ in _payment_calls()}
    norm = lambda s: {(m, p.replace("{request_id}", "{payment_id}")) for m, p in s}
    assert norm(declared) == norm(tested), (declared ^ tested)


def test_a_salesman_cannot_use_any_payment_endpoint_while_payments_is_paused(client, world, monkeypatch):
    monkeypatch.setattr("app.api.v1.payments.PAYMENTS_PAUSED", True)
    for method, path, body in _payment_calls():
        r = getattr(client, method)(f"{API}{path}", headers=H(client, world, "salesman"), **({"json": body} if body is not None else {}))
        assert r.status_code == 403, (method, path, r.status_code)
        assert r.json().get("code") == "PAYMENTS_PAUSED", (method, path, r.text)


def test_no_role_can_mutate_payments_while_payments_is_paused(client, world, monkeypatch):
    """Every mutation endpoint, every role: refused with PAYMENTS_PAUSED before any validation or lookup. Nothing is created or changed."""
    monkeypatch.setattr("app.api.v1.payments.PAYMENTS_PAUSED", True)
    mutations = [c for c in _payment_calls() if c[0] != "get"]
    assert len(mutations) == 10, "a payment mutation endpoint was added or removed: extend _payment_calls"
    for who in ("admin", "office", "salesman", "cust_user1"):
        for method, path, body in mutations:
            r = getattr(client, method)(f"{API}{path}", headers=H(client, world, who), **({"json": body} if body is not None else {}))
            assert r.status_code == 403, (who, method, path, r.status_code)
            assert r.json().get("code") == "PAYMENTS_PAUSED", (who, method, path, r.text)
    for method, path, body in mutations:   # not signed in: still the authentication refusal, never a payment action
        r = getattr(client, method)(f"{API}{path}", **({"json": body} if body is not None else {}))
        assert r.status_code == 401, (method, path, r.status_code)


def test_payment_reads_stay_open_to_admin_and_office_as_an_audit_view_and_closed_to_salesman(client, world, monkeypatch):
    reads = [c for c in _payment_calls() if c[0] == "get"]
    for who in ("admin", "office"):
        for _, path, _b in reads:
            r = client.get(f"{API}{path}", headers=H(client, world, who))
            assert r.status_code != 403 or r.json().get("code") != "PAYMENTS_PAUSED", (who, path, r.text)   # may be 404 for the made-up id, never the pause
        assert client.get(f"{API}/payments", headers=H(client, world, who)).status_code == 200
        assert client.get(f"{API}/payments/counts", headers=H(client, world, who)).status_code == 200
        assert client.get(f"{API}/payments/reversals", headers=H(client, world, who)).status_code == 200
    monkeypatch.setattr("app.api.v1.payments.PAYMENTS_PAUSED", True)
    for _, path, _b in reads:
        r = client.get(f"{API}{path}", headers=H(client, world, "salesman"))
        assert (r.status_code, r.json().get("code")) == (403, "PAYMENTS_PAUSED"), (path, r.text)


def test_the_pause_does_not_change_what_admin_and_office_can_do(client, world):
    for who in ("admin", "office"):
        assert client.get(f"{API}/payments", headers=H(client, world, who)).status_code == 200
        assert client.get(f"{API}/payments/counts", headers=H(client, world, who)).status_code == 200
    assert client.get(f"{API}/payments", headers=H(client, world, "cust_user1")).status_code == 200   # customers: unchanged by this decision
    assert client.get(f"{API}/payments").status_code == 401


def test_a_salesman_reaches_only_his_own_deliveries_and_no_office_operation(client, world, two):
    other = osql("insert into users (full_name, phone, password_hash, role, email) select 'Other Sales', :ph, password_hash, 'SALESMAN', 'o' || substr(md5(random()::text),1,6) || '@example.com' from users where id = :u returning id", u=world.salesman, ph=_phone())[0][0]
    osql("update deliveries set assigned_salesman_id = :o where id = :d", o=other, d=two["dB"])
    sm = lambda: H(client, world, "salesman")
    # reads: only his own, whatever filter he sends
    mine = client.get(f"{API}/deliveries", headers=sm(), params={"salesmanId": str(other)}).json()
    assert [x["id"] for x in mine["items"]] == [two["dA"]]
    assert get(client, world, "salesman", two["dB"]).status_code == 404
    assert client.get(f"{API}/deliveries/counts", headers=sm()).json()["total"] == 1
    # writes: not on somebody else's delivery
    assert record(client, world, "salesman", two["dB"], "DELIVERED").status_code in (403, 404)
    # office-only operations, on his own delivery and on the other one
    for d in (two["dA"], two["dB"]):
        assert client.post(f"{API}/deliveries/{d}/review", headers=sm(), json={"action": "CLOSE", "note": "x"}).status_code == 403
        assert client.post(f"{API}/deliveries/{d}/reminders/acknowledge", headers=sm()).status_code == 403
    assert client.post(f"{API}/deliveries/reminders/run", headers=sm()).status_code == 403
    assert client.get(f"{API}/deliveries/order-reminders", headers=sm()).status_code == 403
    assert client.post(f"{API}/deliveries/order-reminders/{uuid.uuid4()}/acknowledge", headers=sm()).status_code == 403
    # nothing above changed any delivery
    assert osql("select count(*) from delivery_attempts where delivery_id = :d", d=two["dB"])[0][0] == 0
    # admin and office keep their reach
    for who in ("admin", "office"):
        assert client.get(f"{API}/deliveries", headers=H(client, world, who)).json()["total"] >= 2
        assert get(client, world, who, two["dB"]).status_code == 200
        assert client.get(f"{API}/deliveries/order-reminders", headers=H(client, world, who)).status_code == 200
