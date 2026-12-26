"""0043 rollback guard (Phase 9.4): the down script must REFUSE, and change nothing, while any payment history exists. There is no override.

Refusal cases that matter for "changes nothing" are executed for real (committed): if the guard ever failed, the disposable test database would be damaged and the suite would say so.
Every case that is ALLOWED to apply runs inside a transaction that is always rolled back.
"""
import os
import subprocess

import uuid

import pytest

from tests.conftest import _owner, osql
from tests.test_invoices import agency, drinks, L  # noqa: F401  (fixtures + helper)
from tests.test_payments_phase1 import UPI, act, collect, issued, pay  # noqa: F401
from tests.test_payments_phase1 import _payments_workflow_unpaused  # noqa: F401  (autouse: lifts the Salesman payments pause)

DOWN_PATH = os.path.join(os.path.dirname(__file__), "..", "alembic", "proposed", "0043_payments_foundation.down.sql")
_FILE = open(DOWN_PATH, encoding="utf-8").read()
assert _FILE.count("\nbegin;\n") == 1 and _FILE.rstrip().endswith("\ncommit;")
# The shipped script wraps itself in begin / commit (so a client without ON_ERROR_STOP cannot run the tail after a refusal). The harness supplies its own transaction instead, so that the
# cases that are allowed to apply can really be rolled back afterwards; the psql test below runs the shipped file untouched.
DOWN = _FILE.replace("\nbegin;\n", "\n", 1).rstrip()[: -len("commit;")]
REFUSED = "0043 rollback refused"

FINGERPRINT = {
    "payments": "select count(*), coalesce(md5(string_agg(p::text, '|' order by id)), '') from payments p",
    "allocations": "select count(*), coalesce(md5(string_agg(a::text, '|' order by id)), '') from payment_allocations a",
    "columns": "select count(*) from information_schema.columns where table_name = 'payments'",
    "views": "select count(*) from pg_views where schemaname = 'public' and viewname in ('v_confirmed_payments', 'v_invoice_payment_summary')",
    "functions": "select count(*) from pg_proc p join pg_namespace n on n.oid = p.pronamespace where n.nspname = 'public' and p.proname like 'payment\\_%'",
    "status_check": "select pg_get_constraintdef(oid) from pg_constraint where conname = 'payments_status_check'",
    "record_payment_def": "select md5(pg_get_functiondef('invoice_record_payment(uuid, numeric, text, text)'::regprocedure))",
}


def fingerprint(cur):
    out = {}
    for k, q in FINGERPRINT.items():
        cur.execute(q)
        row = cur.fetchone()
        out[k] = tuple(row) if k in ("payments", "allocations") else row[0]
    for k, t in (("events", "payment_events"), ("reversals", "payment_reversals")):
        cur.execute(f"select to_regclass('public.{t}') is not null")
        if cur.fetchone()[0]:
            cur.execute(f"select count(*), coalesce(md5(string_agg(x::text, '|' order by id)), '') from {t} x")
            row = cur.fetchone()
            out[k], out[k + "_md5"] = row[0], row[1]
        else:
            out[k] = out[k + "_md5"] = None
    return out


def run_down(*, commit, before_sql=None, settings=()):
    """Returns (outcome, fingerprint_before, fingerprint_after). outcome is 'REFUSED: ...' or 'APPLIED'. commit=True really commits (only refusals may be run that way)."""
    raw = _owner.raw_connection()
    cur = raw.cursor()
    try:
        for name, value in settings:
            cur.execute("select set_config(%s, %s, false)", (name, value))
        if before_sql:
            cur.execute(before_sql)
        before = fingerprint(cur)
        try:
            cur.execute(DOWN)
            outcome = "APPLIED"
        except Exception as e:      # noqa: BLE001
            outcome = "REFUSED: " + str(e).splitlines()[0]
            raw.rollback()
            if before_sql:      # the crafted state was rolled back with it: only the real database is compared
                before = None
        if commit:
            raw.commit()
        cur2 = raw.cursor()
        after = fingerprint(cur2) if (commit or outcome == "APPLIED") else None
        return outcome, before, after
    finally:
        raw.rollback()
        raw.close()


def make_history(client, world, drinks):
    a = issued(client, world, [L(drinks["coca"], cases=1)])
    b = issued(client, world, [L(drinks["fanta"], cases=1)])
    assert pay(client, world, a, "300").status_code == 201
    assert pay(client, world, a, "100", method="UPI", reference="UPI4821907111").status_code == 201
    p3 = collect(client, world, b, "150", method="UPI", reference=f"UPI{uuid.uuid4().hex[:12]}", key="guard-key-3").json()["id"]
    assert act(client, world, p3, "submit", who="salesman").status_code == 200
    assert act(client, world, p3, "verify").status_code == 200
    p4 = collect(client, world, b, "120", method="UPI", reference=f"UPI{uuid.uuid4().hex[:12]}", key="guard-key-4").json()["id"]
    assert act(client, world, p4, "submit", who="salesman").status_code == 200
    assert act(client, world, p4, "flag", reason="Reference does not match the statement").status_code == 200
    collect(client, world, b, "80", key="guard-key-5")
    return p3, p4


NO_META = ("update payments set status = 'CONFIRMED', idempotency_key = null, submitted_at = null, verified_by = null, verified_at = null, rejected_by = null, rejected_at = null,"
           " review_note = null, flag_reason = null, flagged_at = null, reversed_by = null, reversed_at = null;")
FIRST = "(select id from payments order by received_at limit 1)"


def test_refuses_with_live_payments_and_changes_nothing(client, world, agency, drinks):
    """CONFIRMED + PENDING (one flagged), events, verification, flag and idempotency data: refused, and a COMMITTED run leaves the database exactly as it was."""
    make_history(client, world, drinks)
    assert {"CONFIRMED", "PENDING"} <= {r[0] for r in osql("select status from payments")}
    outcome, before, after = run_down(commit=True)
    assert outcome.startswith("REFUSED: " + REFUSED), outcome
    assert before == after
    assert before["events"] > 0 and before["columns"] > 0 and before["views"] == 2


def test_refusal_message_counts_the_history(client, world, agency, drinks):
    make_history(client, world, drinks)
    outcome, _, _ = run_down(commit=False)
    assert "payment events" in outcome


def test_refuses_with_a_reversal_request_and_a_reversed_payment(client, world, agency, drinks):
    make_history(client, world, drinks)
    pid = osql("select id from payments where status = 'CONFIRMED' order by received_at limit 1")[0][0]
    assert act(client, world, pid, "reversal-request", who="office", reason="audit").status_code == 200
    assert osql("select count(*) from payment_reversals")[0][0] >= 1
    outcome, before, after = run_down(commit=True)
    assert outcome.startswith("REFUSED: " + REFUSED) and before == after
    assert act(client, world, pid, "reverse", who="admin", reason="audit").status_code == 200
    assert osql(f"select status from payments where id = '{pid}'")[0][0] == "REVERSED"
    outcome, before, after = run_down(commit=True)
    assert outcome.startswith("REFUSED: " + REFUSED) and before == after


@pytest.mark.parametrize("settings", [
    [("app.payment_rollback_ok", "on")],                                       # the retired override
    [("app.payment_rollback_ok", "on"), ("app.delivery_rollback_ok", "on")],   # a leaked pooled session carrying every rollback flag
    [("app.role", "ADMIN"), ("app.auth", "on"), ("app.worker", "on")],
])
def test_no_session_setting_bypasses_the_guard(client, world, agency, drinks, settings):
    make_history(client, world, drinks)
    outcome, before, after = run_down(commit=True, settings=settings)
    assert outcome.startswith("REFUSED: " + REFUSED), outcome
    assert before == after


@pytest.mark.parametrize("status", ["REVERSED", "REJECTED", "CANCELLED"])
def test_each_terminal_status_alone_is_refused(client, world, agency, drinks, status):
    make_history(client, world, drinks)
    sql = "truncate payment_events, payment_reversals; alter table payments disable trigger user; " + NO_META + f" update payments set status = '{status}' where id = {FIRST};"
    outcome, _, _ = run_down(commit=False, before_sql=sql)
    assert outcome.startswith("REFUSED: " + REFUSED), outcome


@pytest.mark.parametrize("column,value", [
    ("idempotency_key", "'abcdefgh1234'"), ("submitted_at", "now()"), ("verified_by", "received_by"), ("verified_at", "now()"), ("rejected_by", "received_by"),
    ("rejected_at", "now()"), ("review_note", "'note'"), ("flag_reason", "'reason'"), ("flagged_at", "now()"), ("reversed_by", "received_by"), ("reversed_at", "now()"),
])
def test_each_metadata_column_alone_is_refused(client, world, agency, drinks, column, value):
    make_history(client, world, drinks)
    sql = "truncate payment_events, payment_reversals; alter table payments disable trigger user; " + NO_META + f" update payments set {column} = {value} where id = {FIRST};"
    outcome, _, _ = run_down(commit=False, before_sql=sql)
    assert outcome.startswith("REFUSED: " + REFUSED), outcome


def test_events_alone_are_refused(client, world, agency, drinks):
    make_history(client, world, drinks)
    outcome, _, _ = run_down(commit=False, before_sql="truncate payment_reversals; alter table payments disable trigger user; " + NO_META)
    assert outcome.startswith("REFUSED: " + REFUSED) and "payment events" in outcome


def test_reversal_rows_alone_are_refused(client, world, agency, drinks):
    make_history(client, world, drinks)
    pid = osql("select id from payments where status = 'CONFIRMED' order by received_at limit 1")[0][0]
    assert act(client, world, pid, "reversal-request", who="office", reason="audit").status_code == 200
    outcome, _, _ = run_down(commit=False, before_sql="truncate payment_events; alter table payments disable trigger user; " + NO_META)
    assert outcome.startswith("REFUSED: " + REFUSED) and "reversal records" in outcome


def test_plain_pre_0043_payments_do_not_block_and_survive_the_rollback(client, world, agency, drinks):
    """Payments recorded before 0043 carry none of its data: the rollback applies, and payment + allocation rows are preserved."""
    make_history(client, world, drinks)
    outcome, before, after = run_down(commit=False, before_sql="truncate payment_events, payment_reversals; alter table payments disable trigger user; " + NO_META)
    assert outcome == "APPLIED", outcome
    assert after["events"] is None and after["reversals"] is None and after["views"] == 0
    assert after["allocations"][0] > 0 and after["payments"][0] > 0


def test_the_script_runs_in_one_transaction_even_without_on_error_stop(client, world, agency, drinks):
    """A client that does not stop at the first error (psql default) must not execute the statements after the refusing guard."""
    make_history(client, world, drinks)
    q = "select (select count(*) from payment_events), (select count(*) from information_schema.columns where table_name = 'payments' and column_name = 'verified_by')"
    before = tuple(osql(q)[0])
    url = _owner.url
    env = dict(os.environ, PGPASSWORD=url.password or "")
    r = subprocess.run(["psql", "-h", url.host or "localhost", "-p", str(url.port or 5432), "-U", url.username, "-d", url.database, "-f", DOWN_PATH],
                       env=env, capture_output=True, text=True, timeout=60)
    assert REFUSED in (r.stderr + r.stdout)
    after = tuple(osql(q)[0])
    assert before == after and after[0] > 0 and after[1] == 1
