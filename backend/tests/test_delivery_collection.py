"""Phase 12.3 (proposed migration 0056): "Delivered Successfully" + money collected, in one transaction, on the existing ledger.
Runs only on the disposable local test database (tests/conftest.py); nothing here can reach Supabase."""
import uuid
from decimal import Decimal

import pytest

from tests.conftest import osql
from tests.test_deliveries_phase1 import get, key, two  # noqa: F401  (two is a fixture)
from tests.test_dispatch import bill, shop, stock_total  # noqa: F401
from tests.test_invoices import L, agency  # noqa: F401
from tests.test_discounts_balances import pay
from tests.test_phase2 import API, H


def complete(client, world, who, did, amount=0, method=None, reference=None, k=None):
    body = {"amount": amount}
    if method:
        body["method"] = method
    if reference:
        body["reference"] = reference
    return client.post(f"{API}/deliveries/{did}/complete", headers={**H(client, world, who), "Idempotency-Key": k or key()}, json=body)


def total_of(invoice_id) -> Decimal:
    return Decimal(str(osql("select v.grand_total from invoices i join invoice_versions v on v.id = i.current_version_id where i.id = :i", i=invoice_id)[0][0]))


def verify(client, world, payment_id):
    r = client.post(f"{API}/payments/{payment_id}/verify", headers=H(client, world, "office"))
    assert r.status_code in (200, 201), r.text
    return r


def n_payments(invoice_id) -> int:
    return osql("select count(*) from payments where context_invoice_id = :i", i=invoice_id)[0][0]


def n_attempts(did) -> int:
    return osql("select count(*) from delivery_attempts where delivery_id = :d", d=did)[0][0]


def notes(user_id, kind="DELIVERY_COLLECTION"):
    return osql("select title, body from notifications where recipient_user_id = :u and notification_type = :k order by created_at", u=user_id, k=kind)


def cust_user(customer_id):
    return osql("select user_id from customers where id = :c", c=customer_id)[0][0]


@pytest.fixture
def payments_open(monkeypatch):
    """Office verification and the standalone collection endpoint live in the paused Payments module (app.api.v1.payments.PAYMENTS_PAUSED); only these tests lift it, as test_payments_phase1.py does."""
    monkeypatch.setattr("app.api.v1.payments.PAYMENTS_PAUSED", False)


@pytest.fixture
def mine(client, world, two):
    """The salesman is assigned to the route of both shops (the collection rule is 'this customer is assigned to you')."""
    r = osql("select route_id from customer_route_assignments where customer_id = :c", c=two["cust_a"])[0][0]
    osql("insert into salesman_route_assignments (salesman_id, route_id, effective_from) values (:s, :r, current_date - 30)", s=world.salesman, r=r)
    return two


# ---- the three examples from the brief, with the money rules ---------------------------------------------------------------------------------------------

def test_full_collection_is_pending_until_the_office_verifies_then_the_invoice_is_paid(client, world, mine, payments_open):
    two = mine; did, inv = two["dA"], two["A"]["id"]; total = total_of(inv)
    before = stock_total()
    r = complete(client, world, "salesman", did, str(total), "CASH")
    assert r.status_code == 201, r.text
    d = r.json()
    assert d["status"] == "DELIVERED" and d["closedAt"] is not None and d["attemptsUsed"] == 1
    c = d["collection"]
    assert Decimal(c["invoiceTotal"]) == total and Decimal(c["pendingTotal"]) == total and Decimal(c["paidTotal"]) == 0
    assert c["paymentStatus"] == "UNPAID" and Decimal(c["customerOutstanding"]) == total          # a pending collection never reduces what is owed
    assert [p["status"] for p in c["payments"]] == ["PENDING"] and c["payments"][0]["method"] == "CASH" and c["payments"][0]["collectedByName"]
    assert stock_total() == before                                                                 # no stock moved: an order-linked/manual invoice posts nothing here by default
    verify(client, world, c["payments"][0]["id"])
    c2 = get(client, world, "office", did).json()["collection"]
    assert c2["paymentStatus"] == "PAID" and Decimal(c2["invoiceRemaining"]) == 0 and Decimal(c2["customerOutstanding"]) == 0 and Decimal(c2["paidTotal"]) == total


def test_partial_collection_leaves_the_rest_outstanding(client, world, mine, payments_open):
    two = mine; did, inv = two["dA"], two["A"]["id"]; total = total_of(inv); part = (total * Decimal("0.7")).quantize(Decimal("0.01"))
    d = complete(client, world, "salesman", did, str(part), "UPI", "UTR123456789").json()
    assert d["status"] == "DELIVERED"
    verify(client, world, d["collection"]["payments"][0]["id"])
    c = get(client, world, "office", did).json()["collection"]
    assert c["paymentStatus"] == "PARTIALLY_PAID" and Decimal(c["invoiceRemaining"]) == total - part and Decimal(c["customerOutstanding"]) == total - part


def test_zero_collection_still_completes_the_delivery_and_records_no_payment(client, world, mine):
    two = mine; did, inv = two["dA"], two["A"]["id"]; total = total_of(inv)
    d = complete(client, world, "salesman", did, 0).json()
    assert d["status"] == "DELIVERED" and n_payments(inv) == 0
    assert d["collection"]["paymentStatus"] == "UNPAID" and Decimal(d["collection"]["customerOutstanding"]) == total and d["collection"]["payments"] == []
    body = notes(cust_user(two["cust_a"]))[0][1]
    assert "No payment was collected" in body and two["A"]["invoiceNumber"] in body


@pytest.mark.parametrize("method,ref", [("CASH", None), ("BANK_TRANSFER", "NEFT-778899"), ("UPI", "UPI.ref/12345")])
def test_each_payment_mode_is_recorded_on_the_collection(client, world, mine, method, ref):
    two = mine; total = total_of(two["A"]["id"])
    d = complete(client, world, "salesman", two["dA"], str((total / 2).quantize(Decimal("0.01"))), method, ref).json()
    p = d["collection"]["payments"][0]
    assert p["method"] == method and p["status"] == "PENDING" and p["submittedAt"] is not None and p["reference"] == ref


# ---- validation: nothing is half-recorded ---------------------------------------------------------------------------------------------------------------

@pytest.mark.parametrize("payload", [{"amount": -5, "method": "CASH"}, {"amount": "10.005", "method": "CASH"}, {"amount": 100}, {"amount": 100, "method": "CHEQUE"}])
def test_invalid_amounts_and_methods_are_refused_and_nothing_is_recorded(client, world, mine, payload):
    two = mine
    r = client.post(f"{API}/deliveries/{two['dA']}/complete", headers={**H(client, world, "salesman"), "Idempotency-Key": key()}, json=payload)
    assert r.status_code == 422, r.text
    assert n_attempts(two["dA"]) == 0 and n_payments(two["A"]["id"]) == 0


def test_a_upi_collection_needs_no_transaction_id_but_a_typed_one_must_be_valid(client, world, mine):
    two = mine
    bad = complete(client, world, "salesman", two["dA"], "500.00", "UPI", "ab")
    assert bad.status_code in (400, 422)
    assert n_attempts(two["dA"]) == 0 and n_payments(two["A"]["id"]) == 0 and get(client, world, "salesman", two["dA"]).json()["status"] == "OUT_FOR_DELIVERY"
    r = complete(client, world, "salesman", two["dA"], "500.00", "UPI")
    assert r.status_code == 201, r.text
    assert n_payments(two["A"]["id"]) == 1


def test_more_than_the_customer_owes_is_accepted_and_waits_for_the_office(client, world, mine):
    two = mine; total = total_of(two["A"]["id"])
    r = complete(client, world, "salesman", two["dA"], str(total + 1), "CASH")
    assert r.status_code == 201, r.text
    assert Decimal(r.json()["collection"]["payments"][0]["amount"]) == total + 1 and r.json()["status"] == "DELIVERED"


# ---- duplicates and retries -----------------------------------------------------------------------------------------------------------------------------------

def test_a_retry_with_the_same_key_records_nothing_twice(client, world, mine):
    two = mine; k = key(); total = total_of(two["A"]["id"]); amt = str((total / 2).quantize(Decimal("0.01")))
    a = complete(client, world, "salesman", two["dA"], amt, "CASH", k=k)
    b = complete(client, world, "salesman", two["dA"], amt, "CASH", k=k)
    assert a.status_code == 201 and b.status_code == 201
    assert n_attempts(two["dA"]) == 1 and n_payments(two["A"]["id"]) == 1
    assert a.json()["collection"]["payments"][0]["id"] == b.json()["collection"]["payments"][0]["id"]
    assert len(notes(cust_user(two["cust_a"]))) == 1                                              # one notification, not two
    assert osql("select count(*) from audit_logs where action = 'delivery.complete' and entity_id = :d", d=two["dA"])[0][0] == 1


def test_a_key_reused_for_a_different_amount_or_a_different_request_is_refused(client, world, mine):
    two = mine; k = key(); total = total_of(two["A"]["id"])
    assert complete(client, world, "salesman", two["dA"], str((total / 2).quantize(Decimal("0.01"))), "CASH", k=k).status_code == 201
    r = complete(client, world, "salesman", two["dA"], str((total / 4).quantize(Decimal("0.01"))), "CASH", k=k)
    assert r.status_code in (400, 409, 422) and n_payments(two["A"]["id"]) == 1
    k2 = key(); assert complete(client, world, "salesman", two["dB"], 0, k=k2).status_code == 201
    assert complete(client, world, "salesman", two["dB"], "10.00", "CASH", k=k2).status_code in (400, 409, 422)      # same key, now with money: not a retry
    assert n_payments(two["B"]["id"]) == 0


def test_an_already_delivered_invoice_cannot_be_completed_again_with_a_new_key(client, world, mine):
    two = mine
    assert complete(client, world, "salesman", two["dA"], 0).status_code == 201
    r = complete(client, world, "salesman", two["dA"], "5.00", "CASH")
    assert r.status_code in (400, 409) and n_attempts(two["dA"]) == 1 and n_payments(two["A"]["id"]) == 0


# ---- who can do it ---------------------------------------------------------------------------------------------------------------------------------------------------

def test_only_the_assigned_salesman_can_complete_and_only_he_can_record_money(client, world, mine):
    two = mine
    other = osql("insert into users (full_name, phone, password_hash, role, email) select 'Other Sales', :ph, password_hash, 'SALESMAN', 'o' || substr(md5(random()::text),1,6) || '@t.test' from users where id = :s returning id",
                 ph="9" + str(uuid.uuid4().int)[:9], s=world.salesman)[0][0]
    osql("update deliveries set assigned_salesman_id = :o where id = :d", o=other, d=two["dB"])
    r = complete(client, world, "salesman", two["dB"], 0)                                          # not his delivery
    assert r.status_code in (403, 404) and n_attempts(two["dB"]) == 0
    r = complete(client, world, "office", two["dA"], "100.00", "CASH")                             # staff may not record money for a salesman
    assert r.status_code == 403 and n_attempts(two["dA"]) == 0 and n_payments(two["A"]["id"]) == 0
    assert client.post(f"{API}/deliveries/{two['dA']}/complete", headers={"Idempotency-Key": key()}, json={"amount": 0}).status_code == 401
    assert complete(client, world, "cust_user1", two["dA"], 0).status_code == 403
    assert complete(client, world, "salesman", two["dA"], 0).status_code == 201


def test_the_idempotency_key_is_required(client, world, mine):
    r = client.post(f"{API}/deliveries/{mine['dA']}/complete", headers=H(client, world, "salesman"), json={"amount": 0})
    assert r.status_code in (400, 422)


# ---- accounting over several invoices and later payments ---------------------------------------------------------------------------------------------------

def test_outstanding_across_invoices_and_a_later_payment_is_a_separate_record(client, world, mine, payments_open):
    two = mine; p = two["p"]
    A2 = bill(client, world, two["cust_a"], [L(p, cases=1)])
    a_total, a2_total = total_of(two["A"]["id"]), total_of(A2["id"])
    part = (a_total * Decimal("0.6")).quantize(Decimal("0.01"))
    d = complete(client, world, "salesman", two["dA"], str(part), "CASH").json()
    first = d["collection"]["payments"][0]["id"]
    verify(client, world, first)
    c = get(client, world, "office", two["dA"]).json()["collection"]
    assert Decimal(c["customerOutstanding"]) == (a_total - part) + a2_total                         # previous balance + new invoice - confirmed payment
    later = client.post(f"{API}/invoices/{two['A']['id']}/collections", headers={**H(client, world, "salesman"), "Idempotency-Key": key()}, json={"amount": str(a_total - part), "method": "CASH"})
    assert later.status_code == 201, later.text
    pid = later.json()["id"]
    client.post(f"{API}/payments/{pid}/submit", headers=H(client, world, "salesman"))
    verify(client, world, pid)
    c = get(client, world, "office", two["dA"]).json()["collection"]
    assert Decimal(c["customerOutstanding"]) == a2_total and c["paymentStatus"] == "PAID"
    assert [x["status"] for x in c["payments"]] == ["CONFIRMED", "CONFIRMED"] and c["payments"][0]["id"] == first       # the first payment row was never edited


# ---- the customer notification --------------------------------------------------------------------------------------------------------------------------------

def test_only_the_right_customer_is_notified_with_accurate_amounts(client, world, mine):
    two = mine; total = total_of(two["A"]["id"]); part = (total / 2).quantize(Decimal("0.01"))
    complete(client, world, "salesman", two["dA"], str(part), "UPI", "REF-998877")
    t, body = notes(cust_user(two["cust_a"]))[0]
    assert t == "Delivery & payment update" and two["A"]["invoiceNumber"] in body
    assert f"Rs {total:.2f}" in body and f"Rs {part:.2f}" in body and "UPI" in body and "awaiting verification" in body and "Remaining on this invoice" in body
    assert notes(cust_user(two["cust_b"])) == []


def test_a_notification_failure_never_undoes_the_delivery_or_the_payment(client, world, mine):
    two = mine; total = total_of(two["A"]["id"])
    osql("create or replace function t_fail_note() returns trigger language plpgsql as $$ begin raise exception 'simulated notification failure'; end $$")
    osql("create trigger t_fail_note before insert on notifications for each row when (new.notification_type = 'DELIVERY_COLLECTION') execute function t_fail_note()")
    try:
        r = complete(client, world, "salesman", two["dA"], str(total), "CASH")
    finally:
        osql("drop trigger t_fail_note on notifications"); osql("drop function t_fail_note()")
    assert r.status_code == 201, r.text
    assert r.json()["status"] == "DELIVERED" and n_payments(two["A"]["id"]) == 1 and notes(cust_user(two["cust_a"])) == []


def every_delivery_note(user_id):
    """ALL delivery notifications a customer got, whatever the type: the acceptance rule is exactly ONE per delivery."""
    return osql("select notification_type, body from notifications where recipient_user_id = :u and reference_type = 'DELIVERY' order by created_at", u=user_id)


def test_a_partial_collection_sends_exactly_one_consolidated_notification(client, world, mine):
    two = mine; total = total_of(two["A"]["id"]); part = (total / 2).quantize(Decimal("0.01"))
    complete(client, world, "salesman", two["dA"], str(part), "UPI", "REF-445566")
    got = every_delivery_note(cust_user(two["cust_a"]))
    assert [g[0] for g in got] == ["DELIVERY_COLLECTION"]                                          # no second DELIVERY_UPDATE
    b = got[0][1]
    assert two["A"]["invoiceNumber"] in b and "was delivered" in b and f"Rs {part:.2f}" in b and "UPI" in b and "awaiting verification" in b
    assert f"Remaining on this invoice: Rs {total:.2f}" in b and "Your outstanding balance" in b and "reduces when the collection is verified" in b


def test_a_zero_collection_sends_exactly_one_delivery_only_notification(client, world, mine):
    two = mine; total = total_of(two["A"]["id"])
    complete(client, world, "salesman", two["dA"], 0)
    got = every_delivery_note(cust_user(two["cust_a"]))
    assert [g[0] for g in got] == ["DELIVERY_COLLECTION"]
    assert "No payment was collected at delivery" in got[0][1] and "awaiting verification" not in got[0][1] and f"Rs {total:.2f}" in got[0][1]


def test_retries_and_a_second_delivery_never_add_notifications(client, world, mine):
    two = mine; k = key(); total = total_of(two["A"]["id"]); amt = str((total / 2).quantize(Decimal("0.01")))
    for _ in range(3):
        assert complete(client, world, "salesman", two["dA"], amt, "CASH", k=k).status_code == 201
    assert len(every_delivery_note(cust_user(two["cust_a"]))) == 1
    assert complete(client, world, "salesman", two["dA"], amt, "CASH").status_code in (400, 409, 422)  # a new key on a delivered invoice is refused
    assert len(every_delivery_note(cust_user(two["cust_a"]))) == 1 and n_attempts(two["dA"]) == 1 and n_payments(two["A"]["id"]) == 1


def test_the_normal_delivery_path_keeps_its_own_notification_and_history_is_untouched(client, world, mine):
    """The guard only acts inside the collection action: a plain delivery attempt still sends the usual notice."""
    two = mine
    r = client.post(f"{API}/deliveries/{two['dB']}/attempts", headers={**H(client, world, "salesman"), "Idempotency-Key": key()}, json={"outcome": "DELIVERED", "reason": None, "lines": []})
    assert r.status_code == 201, r.text
    assert [g[0] for g in every_delivery_note(cust_user(two["cust_b"]))] == ["DELIVERY_UPDATE"]


def test_a_failed_consolidated_notification_leaves_delivery_and_payment_and_the_generic_notice_stays_suppressed(client, world, mine):
    two = mine; total = total_of(two["A"]["id"])
    osql("create or replace function t_fail_note2() returns trigger language plpgsql as $$ begin raise exception 'simulated'; end $$")
    osql("create trigger t_fail_note2 before insert on notifications for each row when (new.notification_type = 'DELIVERY_COLLECTION') execute function t_fail_note2()")
    try:
        r = complete(client, world, "salesman", two["dA"], str(total), "CASH")
    finally:
        osql("drop trigger t_fail_note2 on notifications"); osql("drop function t_fail_note2()")
    assert r.status_code == 201 and n_attempts(two["dA"]) == 1 and n_payments(two["A"]["id"]) == 1
    assert every_delivery_note(cust_user(two["cust_a"])) == []                                       # the customer is not told twice; office still sees the delivery and the collection


# ---- stock + history ---------------------------------------------------------------------------------------------------------------------------------------------

def test_no_stock_is_posted_and_the_history_stays_append_only(client, world, mine):
    two = mine
    before = stock_total()
    d = complete(client, world, "salesman", two["dA"], 0).json()
    assert stock_total() == before
    assert [e["event"] for e in d["events"]][:2] == ["CREATED", "ASSIGNED"] and any(e["event"] == "ATTEMPT" for e in d["events"])
    with pytest.raises(Exception):
        osql("update delivery_events set note = 'tampered' where delivery_id = :d", d=two["dA"])
    with pytest.raises(Exception):
        osql("delete from delivery_attempts where delivery_id = :d", d=two["dA"])


def test_the_new_function_is_closed_to_everyone_but_the_runtime_role():
    acl = osql("select has_function_privilege('anon', 'delivery_complete_with_collection(uuid,text,numeric,text,text)', 'execute') where exists (select 1 from pg_roles where rolname = 'anon')")
    assert acl == [] or acl[0][0] is False
    assert osql("select has_function_privilege('public', 'delivery_complete_with_collection(uuid,text,numeric,text,text)', 'execute')")[0][0] is False


def test_with_payments_still_paused_the_delivery_collection_works_but_office_verification_is_blocked(client, world, mine, monkeypatch):
    monkeypatch.setattr("app.api.v1.payments.PAYMENTS_PAUSED", True)
    """The approved scope: only the collection inside the delivery is live. Verifying it (and everything else in the Payments module) stays paused until PAYMENTS_PAUSED is switched off."""
    two = mine; total = total_of(two["A"]["id"])
    d = complete(client, world, "salesman", two["dA"], str(total), "CASH").json()
    pid = d["collection"]["payments"][0]["id"]
    r = client.post(f"{API}/payments/{pid}/verify", headers=H(client, world, "office"))
    assert r.status_code == 403 and r.json()["code"] == "PAYMENTS_PAUSED"
    c = get(client, world, "office", two["dA"]).json()["collection"]
    assert c["payments"][0]["status"] == "PENDING" and Decimal(c["customerOutstanding"]) == total       # the balance honestly does not move until verification
    assert client.post(f"{API}/invoices/{two['A']['id']}/collections", headers={**H(client, world, "salesman"), "Idempotency-Key": key()}, json={"amount": "1.00", "method": "CASH"}).status_code == 403


def test_money_the_office_takes_later_shows_on_the_salesmans_delivered_bill(client, world, mine, payments_open):
    two = mine; did, inv = two["dA"], two["A"]["id"]; total = total_of(inv)
    assert complete(client, world, "salesman", did, 0).status_code == 201

    def row():
        r = client.get(f"{API}/deliveries", params={"stage": "delivered"}, headers=H(client, world, "salesman"))
        assert r.status_code == 200, r.text
        return next(x for x in r.json()["items"] if x["id"] == str(did))

    assert Decimal(row()["paidTotal"]) == 0
    part = (total / 2).quantize(Decimal("0.01"))
    assert pay(client, world, inv, str(part)).status_code == 201           # recorded by the office, not by the salesman
    got = row()
    assert Decimal(got["paidTotal"]) + Decimal(got["collectedPending"]) == part
