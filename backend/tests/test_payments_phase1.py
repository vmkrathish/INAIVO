"""Phase 1 - payments foundation (migration 0043): pending collections, verification, reversal, idempotency, one balance read model.
Test database only; every amount is a test value."""
import threading
import uuid
from decimal import Decimal as D

import pytest
from sqlalchemy import text
from sqlalchemy.exc import DBAPIError

from tests.conftest import PW_HASH, app_conn, hdr, login, osql, run, _phone
from tests.test_invoices import API, H, L, agency, draft, drinks, fake, get, issue  # noqa: F401  (fixtures)

UPI = "UPI4821907365"


@pytest.fixture(autouse=True)
def _payments_workflow_unpaused(monkeypatch):
    """Payments is paused for Salesmen in the running product (tests/test_field_role_scope.py proves that). This file keeps proving the PRESERVED
    implementation and migration 0043 still work end to end, so it lifts the pause for its own tests only."""
    monkeypatch.setattr("app.api.v1.payments.PAYMENTS_PAUSED", False)


def issued(client, world, lines, customer=None):
    d = draft(client, world, lines, customer=customer)
    assert issue(client, world, d["id"]).status_code == 200
    return d["id"]


def collect(client, world, iid, amount, method="CASH", reference=None, key=None, who="salesman"):
    h = dict(H(client, world, who))
    if key:
        h["Idempotency-Key"] = key
    body = {"amount": str(amount), "method": method}
    if reference is not None:
        body["reference"] = reference
    return client.post(f"{API}/invoices/{iid}/collections", headers=h, json=body)


def pay(client, world, iid, amount, method="CASH", reference=None, key=None, who="office"):
    h = dict(H(client, world, who))
    if key:
        h["Idempotency-Key"] = key
    body = {"amount": str(amount), "method": method}
    if reference is not None:
        body["reference"] = reference
    return client.post(f"{API}/invoices/{iid}/payments", headers=h, json=body)


def act(client, world, pid, what, who="office", **body):
    return client.post(f"{API}/payments/{pid}/{what}", headers=H(client, world, who), json=body or None)


def paid(iid):
    return D(str(osql("select paid_total from v_invoice_payment_summary where invoice_id = :i", i=iid)[0][0]))


def owed(customer):
    return D(str(osql("select invoice_customer_outstanding(:c, null)", c=customer)[0][0]))


def status(pid):
    return osql("select status from payments where id = :p", p=pid)[0][0]


# ------------------------------------------------------------- compatibility ----------------------------------------------------------------------------------

def test_office_payment_is_confirmed_at_once_and_allocates_fifo_as_before(client, world, agency, drinks):
    a = issued(client, world, [L(drinks["coca"], cases=1)])      # 910
    b = issued(client, world, [L(drinks["fanta"], cases=1)])
    r = pay(client, world, b, "1000")
    assert r.status_code == 201, r.text
    row = osql("select status, verified_by from payments where context_invoice_id = :i", i=b)[0]
    assert row[0] == "CONFIRMED" and row[1] == world.office
    allocs = {str(x[0]): D(str(x[1])) for x in osql("select pa.invoice_id, pa.allocated_amount from payment_allocations pa join payments p on p.id = pa.payment_id where p.context_invoice_id = :i", i=b)}
    assert allocs[str(b)] == D("910") and allocs[str(a)] == D("90") and paid(a) == D("90") and paid(b) == D("910")


def test_partial_and_multiple_payments_settle_an_invoice(client, world, agency, drinks):
    i = issued(client, world, [L(drinks["coca"], cases=1)])
    for amt in ("100", "300.50"):
        assert pay(client, world, i, amt).status_code == 201
    assert paid(i) == D("400.50") and get(client, world, i).json()["displayStatus"] == "PARTIALLY_PAID"
    assert pay(client, world, i, "509.50").status_code == 201 and get(client, world, i).json()["displayStatus"] == "PAID"
    assert pay(client, world, i, "1", "UPI").status_code == 409          # nothing left to pay: UPI cannot go over, cash may (wallet)


# ------------------------------------------------------------- pending never reduces what is owed ----------------------------------------------------------------

def test_pending_collection_does_not_reduce_outstanding_anywhere(client, world, agency, drinks):
    i = issued(client, world, [L(drinks["coca"], cases=1)])
    before = client.get(f"{API}/customer/dashboard", headers=H(client, world, "cust_user1")).json() if False else None
    c = collect(client, world, i, "400")
    assert c.status_code == 201 and c.json()["status"] == "PENDING" and c.json()["stage"] == "NOT_SUBMITTED"
    pid = c.json()["id"]
    assert osql("select count(*) from payment_allocations where payment_id = :p", p=pid)[0][0] == 0
    assert paid(i) == D("0") and owed(world.cust1) == D("910")
    j = get(client, world, i).json()
    assert D(str(j["outstanding"])) == D("910") and j["displayStatus"] == "ISSUED" and D(str(j["pendingOnInvoice"])) == D("400") and D(str(j["receivedOnInvoice"])) == D("0")
    assert osql("select count(*) from collections where payment_id = :p", p=pid)[0][0] == 1
    assert act(client, world, pid, "submit", who="salesman").status_code == 200
    assert paid(i) == D("0") and owed(world.cust1) == D("910")            # submitted is still pending
    d = act(client, world, pid, "verify")
    assert d.status_code == 200 and d.json()["status"] == "CONFIRMED" and d.json()["verifierName"] == "Office User"
    assert paid(i) == D("400") and owed(world.cust1) == D("510")
    assert get(client, world, i).json()["displayStatus"] == "PARTIALLY_PAID"


def test_a_pending_collection_is_not_in_the_dashboard_total_or_dispatch_paid(client, world, agency, drinks):
    i = issued(client, world, [L(drinks["coca"], cases=1)])
    base = osql("select coalesce(sum(amount), 0) from v_confirmed_payments")[0][0]
    pid = collect(client, world, i, "250").json()["id"]
    assert osql("select coalesce(sum(amount), 0) from v_confirmed_payments")[0][0] == base
    assert paid(i) == 0
    assert act(client, world, pid, "reject", reason="Cash was not handed over").status_code == 200
    assert osql("select coalesce(sum(amount), 0) from v_confirmed_payments")[0][0] == base and owed(world.cust1) >= D("910")


# ------------------------------------------------------------- UPI references ---------------------------------------------------------------------------------------

def test_upi_needs_a_valid_reference_before_it_can_be_confirmed(client, world, agency, drinks):
    i = issued(client, world, [L(drinks["coca"], cases=1)])
    # the office needs an ID only while the administrator's switch asks for it (V6)
    osql("insert into app_settings (setting_key, setting_value, updated_by) values ('payments.upi_reference_required', 'true', :u) on conflict (setting_key) do update set setting_value = 'true'", u=world.admin)
    assert pay(client, world, i, "100", method="UPI").status_code == 400
    assert pay(client, world, i, "100", method="UPI", reference="abc").status_code == 400
    assert pay(client, world, i, "100", method="UPI", reference="bad ref!!").status_code == 400
    assert pay(client, world, i, "100", method="UPI", reference=UPI).status_code == 201
    assert pay(client, world, i, "100", method="BANK_TRANSFER").status_code == 201             # only UPI makes the reference mandatory
    osql("delete from app_settings where setting_key = 'payments.upi_reference_required'")
    # a salesman needs no transaction ID to record or submit a UPI collection; one that is typed must still be valid
    c = collect(client, world, i, "50", method="UPI")
    assert c.status_code == 201
    pid = c.json()["id"]
    assert collect(client, world, i, "50", method="UPI", reference="x").status_code == 400
    r = client.patch(f"{API}/payments/{pid}/reference", headers=H(client, world, "salesman"), json={"reference": UPI})
    assert r.status_code == 200 and r.json()["reference"] == UPI
    assert act(client, world, pid, "submit", who="salesman").status_code == 200


def test_office_flags_a_doubtful_reference_the_salesman_fixes_and_resubmits(client, world, agency, drinks):
    i = issued(client, world, [L(drinks["coca"], cases=1)])
    pid = collect(client, world, i, "100", method="UPI", reference=f"UPI{uuid.uuid4().hex[:12]}").json()["id"]
    assert act(client, world, pid, "submit", who="salesman").status_code == 200
    assert act(client, world, pid, "flag", reason="").status_code == 422
    f = act(client, world, pid, "flag", reason="Reference does not match the bank statement")
    assert f.status_code == 200 and f.json()["stage"] == "FLAGGED" and f.json()["flagReason"]
    assert act(client, world, pid, "verify").status_code == 409                              # not submitted any more
    assert client.patch(f"{API}/payments/{pid}/reference", headers=H(client, world, "salesman"), json={"reference": "UPI0000111122"}).status_code == 200
    assert act(client, world, pid, "submit", who="salesman").status_code == 200
    assert act(client, world, pid, "verify").status_code == 200
    ev = [e[0] for e in osql("select event from payment_events where payment_id = :p order by created_at, id", p=pid)]
    assert ev == ["RECORDED", "SUBMITTED", "FLAGGED", "REFERENCE_UPDATED", "SUBMITTED", "VERIFIED"]


def test_rejection_needs_a_reason_and_keeps_the_record(client, world, agency, drinks):
    i = issued(client, world, [L(drinks["coca"], cases=1)])
    pid = collect(client, world, i, "100").json()["id"]
    assert act(client, world, pid, "reject", reason="no").status_code == 422
    r = act(client, world, pid, "reject", reason="Amount does not match the cash handed in")
    assert r.status_code == 200 and r.json()["status"] == "REJECTED" and r.json()["reviewNote"]
    assert osql("select count(*) from payment_allocations where payment_id = :p", p=pid)[0][0] == 0
    assert act(client, world, pid, "verify").status_code == 409 and act(client, world, pid, "reject", reason="again and again").status_code == 409
    mine = client.get(f"{API}/payments?status=REJECTED", headers=H(client, world, "salesman")).json()
    assert [x["id"] for x in mine["items"]] == [pid]


# ------------------------------------------------------------- duplicates -------------------------------------------------------------------------------------------

def test_the_same_idempotency_key_returns_the_original_payment(client, world, agency, drinks):
    i = issued(client, world, [L(drinks["coca"], cases=1)])
    a = collect(client, world, i, "100", key="key-collect-0001")
    b = collect(client, world, i, "100", key="key-collect-0001")
    assert a.status_code == 201 and b.status_code == 201 and a.json()["id"] == b.json()["id"]
    assert osql("select count(*) from payments where idempotency_key = 'key-collect-0001'")[0][0] == 1
    assert collect(client, world, i, "101", key="key-collect-0001").status_code == 409        # same key, different payment
    assert pay(client, world, i, "100").status_code == 409                                       # the salesman's entry is waiting: the office cannot enter it again
    assert act(client, world, a.json()["id"], "cancel", who="salesman").status_code == 200
    p1 = pay(client, world, i, "100", key="key-office-0001")
    p2 = pay(client, world, i, "100", key="key-office-0001")
    assert p1.status_code == 201 and p2.status_code == 201
    assert osql("select count(*) from payments where idempotency_key = 'key-office-0001'")[0][0] == 1 and paid(i) == D("100")


def test_an_idempotency_key_cannot_be_reused_with_a_different_method_or_reference(client, world, agency, drinks):
    i = issued(client, world, [L(drinks["coca"], cases=1)])
    assert pay(client, world, i, "100", method="UPI", reference="UTR1234567890", key="key-payload-0001").status_code == 201
    assert pay(client, world, i, "100", method="UPI", reference="UTR1234567890", key="key-payload-0001").status_code == 201      # identical replay
    assert pay(client, world, i, "100", method="UPI", reference="UTR9999999999", key="key-payload-0001").status_code == 409      # other reference
    assert pay(client, world, i, "100", method="BANK_TRANSFER", reference="UTR1234567890", key="key-payload-0001").status_code == 409   # other method
    assert osql("select count(*) from payments where idempotency_key = 'key-payload-0001'")[0][0] == 1 and paid(i) == D("100")


def _threads(fns):
    out, errs = [None] * len(fns), [None] * len(fns)

    def wrap(n, fn):
        try:
            out[n] = fn()
        except Exception as e:   # noqa: BLE001
            errs[n] = e
    ts = [threading.Thread(target=wrap, args=(n, f)) for n, f in enumerate(fns)]
    [t.start() for t in ts]
    [t.join() for t in ts]
    return out, errs


def test_concurrent_submissions_with_one_key_record_one_payment(client, world, agency, drinks):
    i = issued(client, world, [L(drinks["coca"], cases=1)])
    key = "key-race-" + uuid.uuid4().hex[:8]

    def go():
        with app_conn(user_id=world.office, role="OFFICE_STAFF", commit=True) as c:
            return run(c, "select payment_record(:i, 100, 'CASH', null, :k, false)", i=i, k=key)[0][0]
    out, errs = _threads([go, go, go, go])
    assert all(e is None for e in errs), errs
    assert len(set(out)) == 1 and osql("select count(*) from payments where idempotency_key = :k", k=key)[0][0] == 1 and paid(i) == D("100")


def test_concurrent_payments_cannot_overpay(client, world, agency, drinks):
    i = issued(client, world, [L(drinks["coca"], cases=1)])           # owes 910

    def go():
        with app_conn(user_id=world.office, role="OFFICE_STAFF", commit=True) as c:
            return run(c, "select payment_record(:i, 600, 'UPI', null, null, false)", i=i)[0][0]
    out, errs = _threads([go, go])
    assert sum(e is None for e in errs) == 1 and sum(e is not None for e in errs) == 1, (out, errs)
    assert paid(i) == D("600") and owed(world.cust1) == D("310")


def test_concurrent_verification_confirms_once(client, world, agency, drinks):
    i = issued(client, world, [L(drinks["coca"], cases=1)])
    pid = collect(client, world, i, "300").json()["id"]
    assert act(client, world, pid, "submit", who="salesman").status_code == 200

    def go():
        with app_conn(user_id=world.office, role="OFFICE_STAFF", commit=True) as c:
            return run(c, "select payment_verify(:p)", p=pid)[0][0]
    out, errs = _threads([go, go, go])
    assert sum(e is None for e in errs) == 1, (out, errs)
    assert paid(i) == D("300") and osql("select count(*) from payment_allocations where payment_id = :p", p=pid)[0][0] == 1
    assert osql("select count(*) from payment_events where payment_id = :p and event = 'VERIFIED'", p=pid)[0][0] == 1


# ------------------------------------------------------------- separation of duties ---------------------------------------------------------------------------------

def test_a_collector_cannot_verify_or_reject_their_own_collection(client, world, agency, drinks):
    i = issued(client, world, [L(drinks["coca"], cases=1)])
    # a staff member who is also the collector (set up directly: the API never lets staff create a pending collection)
    pid = osql("insert into payments (customer_id, payment_reference, payment_method, amount, received_by, status, submitted_at, context_invoice_id) "
               "values (:c, :r, 'CASH', 100, :u, 'PENDING', now(), :i) returning id", c=world.cust1, r="PAY-" + uuid.uuid4().hex[:8], u=world.office, i=i)[0][0]
    assert act(client, world, pid, "verify").status_code == 403 and act(client, world, pid, "reject", reason="not mine to decide").status_code == 403
    assert status(pid) == "PENDING"
    assert act(client, world, pid, "verify", who="admin").status_code == 200                  # someone else can
    # a salesman has no verify / reject / reverse permission at all
    j = collect(client, world, i, "50").json()["id"]
    assert act(client, world, j, "verify", who="salesman").status_code == 403
    assert act(client, world, j, "reject", who="salesman", reason="reject own").status_code == 403
    assert act(client, world, j, "reverse", who="salesman", reason="no way at all").status_code == 403


def test_only_the_collector_can_submit_and_edit(client, world, agency, drinks):
    i = issued(client, world, [L(drinks["coca"], cases=1)])
    pid = collect(client, world, i, "100", method="UPI").json()["id"]
    phone = _phone()
    osql("insert into users (full_name, phone, password_hash, role, email) values ('Other Salesman', :p, :h, 'SALESMAN', :e)", p=phone, h=PW_HASH, e=f"o{uuid.uuid4().hex[:6]}@example.com")
    other = {"Authorization": f"Bearer {login(client, phone)['accessToken']}"}
    assert client.post(f"{API}/payments/{pid}/submit", headers=other).status_code in (403, 404)
    assert client.patch(f"{API}/payments/{pid}/reference", headers=other, json={"reference": UPI}).status_code in (403, 404)
    assert client.get(f"{API}/payments/{pid}", headers=other).status_code == 404


# ------------------------------------------------------------- reversal ---------------------------------------------------------------------------------------------

def _confirmed(client, world, drinks, amount="400"):
    i = issued(client, world, [L(drinks["coca"], cases=1)])
    pid = pay(client, world, i, amount).json()
    pid = osql("select id from payments where context_invoice_id = :i order by received_at desc limit 1", i=i)[0][0]
    return i, pid


def test_office_can_request_but_only_admin_can_execute_a_reversal(client, world, agency, drinks):
    i, pid = _confirmed(client, world, drinks)
    assert act(client, world, pid, "reverse", reason="Wrong customer credited").status_code == 403       # office cannot execute
    assert act(client, world, pid, "reversal-request", reason="").status_code == 422
    r = act(client, world, pid, "reversal-request", reason="Wrong customer credited")
    assert r.status_code == 200 and r.json()["openReversalId"] and status(pid) == "CONFIRMED" and paid(i) == D("400")
    assert act(client, world, pid, "reversal-request", reason="Wrong customer credited").json()["openReversalId"] == r.json()["openReversalId"]   # replay: still one request
    assert osql("select count(*) from payment_reversals where payment_id = :p", p=pid)[0][0] == 1
    assert act(client, world, pid, "reversal-request", who="salesman", reason="not allowed at all").status_code == 403
    assert client.post(f"{API}/payments/reversals/{r.json()['openReversalId']}/decline", headers=H(client, world, "office"), json={"reason": "office cannot decide"}).status_code == 403
    x = act(client, world, pid, "reverse", who="admin", reason="Approved: wrong customer credited")
    assert x.status_code == 200 and x.json()["status"] == "REVERSED" and x.json()["reversals"][0]["status"] == "EXECUTED"
    assert osql("select status from payment_reversals where payment_id = :p", p=pid)[0][0] == "EXECUTED"


def test_reversal_preserves_history_and_restores_the_balance(client, world, agency, drinks):
    a = issued(client, world, [L(drinks["coca"], cases=1)])
    b = issued(client, world, [L(drinks["fanta"], cases=1)])
    assert pay(client, world, b, "1000").status_code == 201                            # 910 on b, 90 on a
    pid = osql("select id from payments where context_invoice_id = :i", i=b)[0][0]
    before = osql("select id, payment_id, invoice_id, allocated_amount from payment_allocations where payment_id = :p order by id", p=pid)
    row = osql("select amount, payment_reference, received_by, received_at from payments where id = :p", p=pid)[0]
    assert owed(world.cust1) == D("820")
    assert act(client, world, pid, "reverse", who="admin", reason="Cheque bounced").status_code == 200
    assert osql("select payment_id, invoice_id, allocated_amount from payment_allocations where payment_id = :p order by id", p=pid) == [tuple(x[1:]) for x in before]   # allocations kept
    assert osql("select amount, payment_reference, received_by, received_at from payments where id = :p", p=pid)[0] == row                                         # payment kept
    assert paid(a) == D("0") and paid(b) == D("0") and owed(world.cust1) == D("1820")                                                                          # excluded from every balance
    assert get(client, world, a).json()["displayStatus"] == "ISSUED" and get(client, world, b).json()["displayStatus"] == "ISSUED"
    assert osql("select coalesce(sum(amount), 0) from v_confirmed_payments where id = :p", p=pid)[0][0] == 0
    assert [e[0] for e in osql("select event from payment_events where payment_id = :p order by created_at, id", p=pid)] == ["RECORDED", "REVERSED"]
    again = act(client, world, pid, "reverse", who="admin", reason="Cheque bounced")                                                                          # replay is harmless
    assert again.status_code == 200 and osql("select count(*) from payment_reversals where payment_id = :p", p=pid)[0][0] == 1
    assert pay(client, world, b, "1820").status_code == 201 and owed(world.cust1) == D("0")                                                                   # the debt can be paid again
    h = osql("select action from audit_logs where entity_type = 'payment' and entity_id = :p", p=pid)
    assert "payment.reversed" in [x[0] for x in h]


def test_history_is_append_only_and_money_facts_cannot_change(client, world, agency, drinks):
    i, pid = _confirmed(client, world, drinks)
    for sql in ("update payments set amount = 1 where id = :p", "update payments set received_by = customer_id where id = :p",
                "update payments set status = 'REVERSED' where id = :p",          # status moves only through the workflow
                "update payments set status = 'PENDING' where id = :p", "update payments set transaction_reference = 'CHANGED12345' where id = :p",
                "update payment_events set note = 'x' where payment_id = :p", "delete from payment_events where payment_id = :p",
                "update payment_allocations set allocated_amount = 1 where payment_id = :p"):
        with pytest.raises(DBAPIError):
            osql(sql, p=pid)
    with pytest.raises(DBAPIError):            # an allocation can only belong to a confirmed payment
        pend = osql("insert into payments (customer_id, payment_reference, payment_method, amount, received_by, status) values (:c, :r, 'CASH', 5, :u, 'PENDING') returning id",
                    c=world.cust1, r="PAY-" + uuid.uuid4().hex[:8], u=world.salesman)[0][0]
        osql("insert into payment_allocations (payment_id, invoice_id, allocated_amount) values (:p, :i, 5)", p=pend, i=i)


def test_an_invoice_with_money_cannot_be_cancelled_until_the_payment_is_reversed(client, world, agency, drinks):
    i = issued(client, world, [L(drinks["coca"], cases=1)])
    pid = collect(client, world, i, "100").json()["id"]
    body = {"reason": "Issued to the wrong customer"}
    assert client.post(f"{API}/invoices/{i}/cancel", headers=H(client, world, "admin"), json=body).status_code == 409             # pending money blocks it
    assert act(client, world, pid, "reject", reason="Not received at all").status_code == 200
    assert pay(client, world, i, "50").status_code == 201
    assert client.post(f"{API}/invoices/{i}/cancel", headers=H(client, world, "admin"), json=body).status_code == 409             # confirmed money blocks it
    p2 = osql("select id from payments where context_invoice_id = :i and status = 'CONFIRMED'", i=i)[0][0]
    assert act(client, world, p2, "reverse", who="admin", reason="Entered by mistake").status_code == 200
    assert client.post(f"{API}/invoices/{i}/cancel", headers=H(client, world, "admin"), json=body).status_code == 200


# ------------------------------------------------------------- roles and isolation ---------------------------------------------------------------------------------

def test_a_salesman_collects_only_for_assigned_customers_and_sees_only_his_own(client, world, agency, drinks):
    mine = issued(client, world, [L(drinks["coca"], cases=1)])
    other = issued(client, world, [L(drinks["coca"], cases=1)], customer=world.cust2)       # cust2 is not on the salesman's route
    assert collect(client, world, other, "100").status_code in (403, 404)
    pid = collect(client, world, mine, "100").json()["id"]
    lst = client.get(f"{API}/payments", headers=H(client, world, "salesman")).json()
    assert pid in [x["id"] for x in lst["items"]] and all(x["customerId"] == str(world.cust1) for x in lst["items"])
    assert client.get(f"{API}/payments/{pid}", headers=H(client, world, "salesman")).status_code == 200
    # the salesman's own view never shows another person's decision details
    assert "verifierName" not in client.get(f"{API}/payments/{pid}", headers=H(client, world, "salesman")).json()
    # a salesman cannot record a CONFIRMED payment through the office endpoint, nor write the table directly
    assert pay(client, world, mine, "10", who="salesman").status_code == 403
    with app_conn(user_id=world.salesman, role="SALESMAN") as c:
        with pytest.raises(DBAPIError):
            run(c, "insert into payments (customer_id, payment_reference, payment_method, amount, received_by, status) values (:c, :r, 'CASH', 5, :u, 'CONFIRMED')",
                c=world.cust1, r="PAY-" + uuid.uuid4().hex[:8], u=world.salesman)


def test_customers_see_only_their_own_confirmed_payments(client, world, agency, drinks):
    i = issued(client, world, [L(drinks["coca"], cases=1)])
    i2 = issued(client, world, [L(drinks["fanta"], cases=1)], customer=world.cust2)
    assert pay(client, world, i, "200").status_code == 201 and pay(client, world, i2, "300").status_code == 201
    pend = collect(client, world, i, "100").json()["id"]
    lst = client.get(f"{API}/payments", headers=H(client, world, "cust_user1")).json()
    assert [D(str(x["amount"])) for x in lst["items"]] == [D("200")] and all(x["customerId"] == str(world.cust1) for x in lst["items"])
    assert all(k not in lst["items"][0] for k in ("collectorName", "verifierName", "reviewNote", "flagReason", "stage"))
    mine = lst["items"][0]["id"]
    d = client.get(f"{API}/payments/{mine}", headers=H(client, world, "cust_user1")).json()
    assert d["allocations"] and "events" not in d
    other = osql("select id from payments where customer_id = :c", c=world.cust2)[0][0]
    assert client.get(f"{API}/payments/{other}", headers=H(client, world, "cust_user1")).status_code == 404
    assert client.get(f"{API}/payments/{pend}", headers=H(client, world, "cust_user1")).status_code == 404              # pending is invisible to the customer
    for what in ("verify", "submit"):
        assert act(client, world, mine, what, who="cust_user1").status_code == 403
    assert collect(client, world, i, "10", who="cust_user1").status_code == 403 and pay(client, world, i, "10", who="cust_user1").status_code == 403
    assert act(client, world, mine, "reverse", who="cust_user1", reason="customer cannot reverse").status_code == 403


def test_the_review_screens_show_the_right_data_to_each_staff_role(client, world, agency, drinks):
    i = issued(client, world, [L(drinks["coca"], cases=1)])
    pid = collect(client, world, i, "100").json()["id"]
    act(client, world, pid, "submit", who="salesman")
    q = client.get(f"{API}/payments?stage=awaiting", headers=H(client, world, "office")).json()
    assert pid in [x["id"] for x in q["items"]] and q["items"][0]["stage"] == "AWAITING_VERIFICATION"
    n = client.get(f"{API}/payments/counts", headers=H(client, world, "office")).json()
    assert n["awaitingVerification"] >= 1 and "openReversalRequests" in n
    assert client.get(f"{API}/payments/counts", headers=H(client, world, "cust_user1")).status_code == 403
    assert client.get(f"{API}/payments/reversals", headers=H(client, world, "salesman")).status_code == 403
    assert client.get(f"{API}/payments/reversals", headers=H(client, world, "admin")).status_code == 200
    d = client.get(f"{API}/payments/{pid}", headers=H(client, world, "admin")).json()
    assert d["collectorName"] == "Sales User" and [e["event"] for e in d["events"]] == ["RECORDED", "SUBMITTED"]


# ------------------------------------------------------------- cancelling an unsubmitted collection ---------------------------------------------------------------
def test_the_collector_can_cancel_an_unsubmitted_collection_and_nothing_else_changes(client, world, agency, drinks):
    i = issued(client, world, [L(drinks["coca"], cases=2)])
    before_owed, before_paid = owed(world.cust1), paid(i)
    n0 = client.get(f"{API}/payments/counts", headers=H(client, world, "office")).json()["notSubmitted"]
    pid = collect(client, world, i, "150", key="cancel-1").json()["id"]
    assert client.get(f"{API}/payments/counts", headers=H(client, world, "office")).json()["notSubmitted"] == n0 + 1
    assert osql("select count(*) from collections where payment_id = :p", p=pid)[0][0] == 1
    r = act(client, world, pid, "cancel", who="salesman", reason="Entered the wrong amount")
    assert r.status_code == 200 and r.json()["status"] == "CANCELLED"
    assert status(pid) == "CANCELLED"
    assert owed(world.cust1) == before_owed and paid(i) == before_paid                         # no balance change
    assert osql("select count(*) from payment_allocations where payment_id = :p", p=pid)[0][0] == 0
    assert osql("select count(*) from payments where id = :p and amount = 150", p=pid)[0][0] == 1       # the record is kept, unchanged
    assert osql("select count(*) from collections where payment_id = :p", p=pid)[0][0] == 1
    ev = osql("select event, actor_id, note from payment_events where payment_id = :p order by created_at, id", p=pid)
    assert [e[0] for e in ev] == ["RECORDED", "CANCELLED"] and ev[1][1] == world.salesman and ev[1][2] == "Entered the wrong amount"
    again = act(client, world, pid, "cancel", who="salesman")                                  # a repeat is harmless and adds no second event
    assert again.status_code == 200 and osql("select count(*) from payment_events where payment_id = :p", p=pid)[0][0] == 2
    mine = client.get(f"{API}/payments", headers=H(client, world, "salesman")).json()["items"]
    assert [x["status"] for x in mine if x["id"] == pid] == ["CANCELLED"]
    assert pid not in [x["id"] for x in client.get(f"{API}/payments", params={"stage": "awaiting"}, headers=H(client, world, "office")).json()["items"]]
    assert client.get(f"{API}/payments/counts", headers=H(client, world, "office")).json()["notSubmitted"] == n0       # it no longer counts as open work
    # the cancelled collection can go no further
    assert act(client, world, pid, "submit", who="salesman").status_code == 409
    assert act(client, world, pid, "verify").status_code == 409 and act(client, world, pid, "reject", reason="too late now").status_code == 409
    assert client.patch(f"{API}/payments/{pid}/reference", headers=H(client, world, "salesman"), json={"reference": UPI}).status_code == 409
    assert osql("select count(*) from payment_allocations where payment_id = :p", p=pid)[0][0] == 0


def test_row_security_and_the_api_agree_for_all_four_roles(client, world, agency, drinks):
    i = issued(client, world, [L(drinks["coca"], cases=2)])
    confirmed = pay(client, world, i, "40").json()["id"]                                      # CONFIRMED, recorded by the office
    pending = collect(client, world, i, "60").json()["id"]                                    # PENDING, collected by the salesman
    pend_id = osql("select id from payments where context_invoice_id = :i and status = 'PENDING'", i=i)[0][0]
    conf_id = osql("select id from payments where context_invoice_id = :i and status = 'CONFIRMED'", i=i)[0][0]
    who = {"admin": (world.admin, "ADMIN"), "office": (world.office, "OFFICE_STAFF"), "salesman": (world.salesman, "SALESMAN"), "cust_user1": (world.cust_user1, "CUSTOMER"), "cust_user2": (world.cust_user2, "CUSTOMER")}
    expect = {                                            # (can see the pending collection, can see the confirmed payment)
        "admin": (True, True), "office": (True, True),
        "salesman": (True, False),                         # his own collection only, not a payment the office recorded
        "cust_user1": (False, True),                       # the customer: confirmed payments only
        "cust_user2": (False, False),                      # another customer: nothing
    }
    for name, (uid, role) in who.items():
        with app_conn(user_id=uid, role=role) as c:
            rls = (run(c, "select count(*) from payments where id = :p", p=pend_id)[0][0] == 1, run(c, "select count(*) from payments where id = :p", p=conf_id)[0][0] == 1)
        api = tuple(client.get(f"{API}/payments/{x}", headers=H(client, world, name)).status_code == 200 for x in (pend_id, conf_id))
        assert rls == expect[name] and api == expect[name], (name, rls, api)
    assert pending and confirmed


def test_a_cancelled_collection_is_invisible_to_every_read_model_a_settlement_must_use(client, world, agency, drinks):
    """No settlement calculation exists yet (Phase 3). This pins the contract it must build on: money that counts is read only through v_confirmed_payments / v_invoice_payment_summary,
    and a cancelled payment, together with its collections row (which is kept for audit), is in none of them - exactly like a rejected one."""
    i = issued(client, world, [L(drinks["coca"], cases=2)])
    gone = collect(client, world, i, "80").json()["id"]
    assert act(client, world, gone, "cancel", who="salesman").status_code == 200
    rej = collect(client, world, i, "90").json()["id"]
    assert act(client, world, rej, "submit", who="salesman").status_code == 200 and act(client, world, rej, "reject", reason="Not received").status_code == 200
    kept = collect(client, world, i, "70").json()["id"]
    assert osql("select count(*) from collections where payment_id in (:a, :b)", a=gone, b=rej)[0][0] == 2                      # the rows stay
    for pid in (gone, rej):
        assert osql("select count(*) from collections c join v_confirmed_payments p on p.id = c.payment_id where c.payment_id = :p", p=pid)[0][0] == 0
        assert osql("select count(*) from payment_allocations where payment_id = :p", p=pid)[0][0] == 0
    pending = D(str(osql("select pending_on_invoice from v_invoice_payment_summary where invoice_id = :i", i=i)[0][0]))
    assert pending == D("70")                                                                                                   # only the collection still awaiting a decision
    assert osql("select count(*) from collections c join v_confirmed_payments p on p.id = c.payment_id where c.payment_id = :p", p=kept)[0][0] == 0   # pending is not confirmed either


def test_a_submitted_collection_cannot_be_cancelled_by_the_salesman(client, world, agency, drinks):
    i = issued(client, world, [L(drinks["coca"], cases=1)])
    pid = collect(client, world, i, "100").json()["id"]
    assert act(client, world, pid, "submit", who="salesman").status_code == 200
    r = act(client, world, pid, "cancel", who="salesman")
    assert r.status_code == 409 and "submitted" in r.json()["message"].lower()
    assert status(pid) == "PENDING"
    # once the office has decided it, cancelling is unavailable too
    assert act(client, world, pid, "verify").status_code == 200
    assert act(client, world, pid, "cancel", who="salesman").status_code == 409 and status(pid) == "CONFIRMED"
    j = collect(client, world, i, "50").json()["id"]
    assert act(client, world, j, "submit", who="salesman").status_code == 200
    assert act(client, world, j, "reject", reason="Not received in the bank").status_code == 200
    assert act(client, world, j, "cancel", who="salesman").status_code == 409 and status(j) == "REJECTED"
    assert act(client, world, pid, "reverse", who="admin", reason="Recorded against the wrong shop").status_code == 200
    assert act(client, world, pid, "cancel", who="salesman").status_code == 409 and status(pid) == "REVERSED"


def test_only_the_original_collector_can_cancel_and_other_roles_cannot(client, world, agency, drinks):
    i = issued(client, world, [L(drinks["coca"], cases=1)])
    pid = collect(client, world, i, "100").json()["id"]
    phone = _phone()
    osql("insert into users (full_name, phone, password_hash, role, email) values ('Other Salesman', :p, :h, 'SALESMAN', :e)", p=phone, h=PW_HASH, e=f"o{uuid.uuid4().hex[:6]}@example.com")
    other = {"Authorization": f"Bearer {login(client, phone)['accessToken']}"}
    assert client.post(f"{API}/payments/{pid}/cancel", headers=other, json={}).status_code in (403, 404)
    for who in ("office", "admin", "cust_user1"):
        assert act(client, world, pid, "cancel", who=who).status_code == 403
    assert status(pid) == "PENDING"
    # database level: the restricted runtime role cannot change status or write history directly, whoever is signed in
    for uid, role in ((world.salesman, "SALESMAN"), (world.office, "OFFICE_STAFF")):
        with app_conn(user_id=uid, role=role) as c:
            try:
                assert c.execute(text("update payments set status = 'CANCELLED' where id = :p"), {"p": pid}).rowcount == 0     # row security gives the runtime role no UPDATE at all
            except DBAPIError:
                pass                                                                                                        # (or the database refuses it outright)
    with app_conn(user_id=world.salesman, role="SALESMAN") as c:
        with pytest.raises(DBAPIError):
            run(c, "insert into payment_events (payment_id, event, actor_id) values (:p, 'CANCELLED', :u)", p=pid, u=world.salesman)
        with pytest.raises(DBAPIError):
            run(c, "select payment_cancel(:p, null)", p=osql("insert into payments (customer_id, payment_reference, payment_method, amount, received_by, status) "
                "values (:c, :r, 'CASH', 5, :u, 'PENDING') returning id", c=world.cust1, r="PAY-" + uuid.uuid4().hex[:8], u=world.office)[0][0])     # someone else's collection
    assert status(pid) == "PENDING"


def test_a_collection_sent_back_by_the_office_can_be_cancelled_and_history_stays(client, world, agency, drinks):
    i = issued(client, world, [L(drinks["coca"], cases=1)])
    pid = collect(client, world, i, "100", method="UPI", reference=f"UPI{uuid.uuid4().hex[:12]}").json()["id"]
    assert act(client, world, pid, "submit", who="salesman").status_code == 200
    assert act(client, world, pid, "flag", reason="Reference looks wrong").status_code == 200
    assert act(client, world, pid, "cancel", who="salesman").status_code == 200
    ev = [e[0] for e in osql("select event from payment_events where payment_id = :p order by created_at, id", p=pid)]
    assert ev == ["RECORDED", "SUBMITTED", "FLAGGED", "CANCELLED"]
    with pytest.raises(DBAPIError):                                                            # the audit trail cannot be edited afterwards
        osql("delete from payment_events where payment_id = :p and event = 'CANCELLED'", p=pid)
    with pytest.raises(DBAPIError):                                                            # a cancelled payment can never be revived
        osql("update payments set status = 'PENDING' where id = :p", p=pid)
    detail = client.get(f"{API}/payments/{pid}", headers=H(client, world, "cust_user1"))
    assert detail.status_code == 404                                                           # a customer never sees a cancelled collection


def test_a_salesman_sees_the_amount_of_his_own_collections_but_no_prices(client, world, agency, drinks):
    i = issued(client, world, [L(drinks["coca"], cases=1)])
    made = collect(client, world, i, "125.50")
    assert made.status_code == 201 and made.json()["amount"] == "125.50"
    pid = made.json()["id"]
    lst = client.get(f"{API}/payments", headers=H(client, world, "salesman")).json()["items"]
    assert [x["amount"] for x in lst if x["id"] == pid] == ["125.50"]
    assert client.get(f"{API}/payments/{pid}", headers=H(client, world, "salesman")).json()["amount"] == "125.50"
    inv = client.get(f"{API}/invoices/{i}", headers=H(client, world, "salesman")).json()
    assert "pieceMrp" not in str(inv) and "creditLimit" not in str(inv) and "amount" not in str(inv.get("payments", ""))   # prices behind the rate, credit and payment amounts stay hidden (the document totals are released: test_invoice_roles_phase1)
