"""Migration 0052: delivery_reminders_run / order_reminders_run are global SECURITY DEFINER runners. Through a runtime login they now need a staff request context or the scheduler's worker flag,
and a clock within 60 seconds of now(). Owners (migrations, tests, pg_cron) are unrestricted, as before. Test database only, disposable identities.

Every negative case below is a hard assertion. The one characterization test (test_a_forged_context_...) documents a limit on purpose: the context is the same per-request context row-level
security uses, so the guard is exactly as strong as RLS; the clock window is what holds even then."""
import hashlib
import threading

import pytest
from sqlalchemy.exc import DBAPIError

from tests.conftest import app_conn, osql, run
from tests.test_deliveries_phase1 import get, key, record, two  # noqa: F401  (two is a fixture)
from tests.test_deliveries_reminders import MON_PENDING, only, rem as drem
from tests.test_invoices import agency  # noqa: F401
from tests.test_order_reminders import clean_settings, placed, rem  # noqa: F401  (fixtures)
from tests.test_phase2 import API, H
from tests.test_scheduler import always_open  # noqa: F401  (fixture: no quiet hours, every day a working day)

import os
PROPOSED = os.path.join(os.path.dirname(__file__), "..", "alembic", "proposed")
RUNNERS = ("delivery_reminders_run", "order_reminders_run")
NOW = "now()"


def _sql(name):
    return open(os.path.join(PROPOSED, name), encoding="utf-8").read()


def call(fn, clock=NOW, **ctx):
    """One runner call through the restricted runtime role (the role the API connects as), committed like a real request."""
    with app_conn(commit=True, **ctx) as c:
        return run(c, f"select {fn}({clock})")[0][0]


def denied(fn, clock=NOW, **ctx):
    with pytest.raises(DBAPIError) as e:
        call(fn, clock, **ctx)
    return str(e.value)


def snapshot():
    """Everything a runner could create or change, as one hash: reminder rows and notifications (ids, status, text)."""
    parts = [osql("select id, order_id, sequence, status, sent_at from order_reminders order by id"), osql("select id, delivery_id, sequence, status, sent_at from delivery_reminders order by id"),
             osql("select id, recipient_user_id, notification_type, reference_id, title, body, read_at from notifications order by id")]
    return hashlib.sha256(repr(parts).encode()).hexdigest()


@pytest.fixture
def due_order(client, world, placed, always_open):     # a confirmed, undispatched order older than a day, and a day/hour that is always open
    return placed["id"]


# ------------------------------------------------------------------ shape: grants, ownership, bodies -------------------------------------------------------------------

def test_wrappers_and_cores_have_the_intended_owners_grants_and_settings():
    for fn in RUNNERS:
        w = osql("select pg_get_userbyid(proowner), prosecdef, proconfig::text, prosrc from pg_proc where oid = cast(:s as regprocedure)", s=f"public.{fn}(timestamptz)")[0]
        c = osql("select pg_get_userbyid(proowner), prosecdef, proconfig::text, prosrc from pg_proc where oid = cast(:s as regprocedure)", s=f"public.{fn}_core(timestamptz)")[0]
        assert w[0] == c[0] and w[1] is True and c[1] is True                              # same owner, both DEFINER
        assert "search_path=public, pg_temp" in w[2] and "search_path=public, pg_temp" in c[2]
        assert f"{fn}_core" in w[3] and "pg_try_advisory_xact_lock" in c[3] and f"hashtextextended('{fn}', 0)" in c[3]       # the real body and its lock key are untouched
        assert osql("select has_function_privilege('inaivo_app', cast(:s as regprocedure), 'execute')", s=f"public.{fn}(timestamptz)")[0][0] is True
        assert osql("select has_function_privilege('inaivo_app', cast(:s as regprocedure), 'execute')", s=f"public.{fn}_core(timestamptz)")[0][0] is False
        for s in (f"public.{fn}(timestamptz)", f"public.{fn}_core(timestamptz)"):
            assert osql("select not exists (select 1 from aclexplode(coalesce(p.proacl, acldefault('f', p.proowner))) a where a.grantee = 0) from pg_proc p where p.oid = cast(:s as regprocedure)", s=s)[0][0]
            for role in ("anon", "authenticated"):
                if osql("select count(*) from pg_roles where rolname = :r", r=role)[0][0]:
                    assert osql("select has_function_privilege(:r, cast(:s as regprocedure), 'execute')", r=role, s=s)[0][0] is False


def test_the_core_functions_are_not_reachable_by_any_runtime_session():
    for fn in RUNNERS:
        for ctx in (dict(user_id=None), dict(worker=True)):
            assert "permission denied" in denied(f"{fn}_core", **ctx).lower()


# ------------------------------------------------------------------ customers and salesmen: refused, nothing created ----------------------------------------------------

@pytest.mark.parametrize("fn", RUNNERS)
@pytest.mark.parametrize("who,role", [("cust_user2", "CUSTOMER"), ("cust_user1", "CUSTOMER"), ("salesman", "SALESMAN")])
def test_customer_and_salesman_sessions_cannot_run_either_runner_and_change_nothing(client, world, due_order, two, fn, who, role):
    only(world, two)
    before = snapshot()
    for clock in (NOW, "now() + interval '10 years'"):
        msg = denied(fn, clock, user_id=getattr(world, who), role=role)
        assert "only staff or the reminder scheduler" in msg.lower() or "reminder clock" in msg.lower()
    assert snapshot() == before
    assert rem(due_order) == [] and drem(two["dA"]) == []


def test_one_customer_cannot_trigger_reminders_for_another_customers_order(client, world, due_order):
    before = snapshot()
    denied("order_reminders_run", user_id=world.cust_user2, role="CUSTOMER")      # customer two against customer one's order
    assert rem(due_order) == [] and snapshot() == before


def test_no_session_without_any_context_can_run_them_either(client, world, due_order, two):
    only(world, two)
    before = snapshot()
    for fn in RUNNERS:
        assert "only staff" in denied(fn).lower()
    assert snapshot() == before


# ------------------------------------------------------------------ the legitimate callers keep working ---------------------------------------------------------------------

@pytest.mark.parametrize("who,role", [("office", "OFFICE_STAFF"), ("admin", "ADMIN")])
def test_office_and_admin_sessions_run_both_runners_and_staff_are_notified_once(client, world, due_order, two, who, role):
    only(world, two)
    assert call("order_reminders_run", user_id=getattr(world, who), role=role) >= 1
    assert call("delivery_reminders_run", user_id=getattr(world, who), role=role) >= 1
    assert rem(due_order) == [(1, "FIRST_DAY", "SENT")] and drem(two["dA"]) == [(1, "FIRST_DAY", "SENT")]
    assert osql("select count(*) from notifications where reference_type = 'ORDER' and reference_id = :o", o=due_order)[0][0] >= 2
    assert osql("select count(*) from notifications where reference_type = 'ORDER' and reference_id = :o and recipient_user_id in (select id from users where role in ('CUSTOMER', 'SALESMAN'))", o=due_order)[0][0] == 0
    assert osql("select count(*) from notifications where notification_type = 'DELIVERY_REMINDER' and reference_id = :d and recipient_user_id in (select id from users where role in ('CUSTOMER', 'SALESMAN'))", d=two["dA"])[0][0] == 0


@pytest.mark.parametrize("fn", RUNNERS)
def test_the_scheduler_worker_identity_runs_both_runners(client, world, due_order, two, fn):
    only(world, two)
    assert call(fn, worker=True) >= 1
    assert call(fn, worker=True) == 0                                         # and a repeat creates nothing


def test_the_manual_button_and_the_scheduler_endpoint_still_work_end_to_end(client, world, due_order, two, monkeypatch):
    from pydantic import SecretStr
    from app.core.config import get_settings
    only(world, two)
    monkeypatch.setattr(get_settings(), "scheduler_secret", SecretStr("test-only-scheduler-secret-0123456789-abcdefghij"))
    r = client.post(f"{API}/internal/reminders/run", headers={"X-Scheduler-Token": "test-only-scheduler-secret-0123456789-abcdefghij"})
    assert r.status_code == 200 and r.json()["created"] >= 1
    assert rem(due_order) == [(1, "FIRST_DAY", "SENT")]
    assert client.post(f"{API}/deliveries/reminders/run", headers=H(client, world, "office")).status_code == 200
    assert client.post(f"{API}/deliveries/reminders/run", headers=H(client, world, "admin")).status_code == 200
    for who in ("salesman", "cust_user1"):
        assert client.post(f"{API}/deliveries/reminders/run", headers=H(client, world, who)).status_code in (401, 403)


def test_the_owner_path_is_unrestricted_as_before_for_migrations_tests_and_pg_cron(client, world, placed):
    osql("select order_reminders_run(cast('2026-11-03 04:30:00+00' as timestamptz))")       # an explicit historic clock, no request context at all
    assert rem(placed["id"]) == [(1, "FIRST_DAY", "SENT")]
    assert isinstance(osql("select public.delivery_reminders_run()")[0][0], int)               # exactly what the optional pg_cron job runs


# ------------------------------------------------------------------ the clock ----------------------------------------------------------------------------------------------

@pytest.mark.parametrize("who", [dict(user_id="office", role="OFFICE_STAFF"), dict(user_id="admin", role="ADMIN"), dict(worker=True)])
@pytest.mark.parametrize("fn", RUNNERS)
def test_no_runtime_caller_can_set_a_clock_other_than_now(client, world, due_order, fn, who):
    who = dict(who)
    if who.get("user_id"):
        who["user_id"] = getattr(world, who["user_id"])
    before = snapshot()
    for clock in ("now() + interval '10 years'", "now() + interval '2 minutes'", "now() - interval '2 minutes'", "null"):
        assert "clock" in denied(fn, clock, **who).lower()
    assert snapshot() == before
    assert osql("select count(*) from order_reminders where sent_at > now() + interval '1 minute'")[0][0] == 0
    call(fn, "now() + interval '30 seconds'", **who)                                  # inside the window: accepted (idempotent, real time)


def test_a_far_future_stamp_can_no_longer_stall_the_repeat_chain(client, world, due_order):
    denied("order_reminders_run", "now() + interval '10 years'", user_id=world.office, role="OFFICE_STAFF")
    call("order_reminders_run", user_id=world.office, role="OFFICE_STAFF")
    assert osql("select sent_at <= now() + interval '1 minute' from order_reminders where order_id = :o", o=due_order)[0][0] is True


def test_a_forged_context_is_as_strong_as_row_level_security_but_the_clock_still_holds(client, world, due_order):
    """CHARACTERIZATION, not a defect fix: a session that can run arbitrary SQL can also set the request context GUCs (that is true of every RLS policy). It can then run the
    runner for the CURRENT moment, which is what the scheduler does every 30 minutes anyway: idempotent, staff-only notifications. It still cannot move the clock."""
    with app_conn(commit=True) as c:
        c.exec_driver_sql("select set_config('app.worker', 'on', true)")
        assert run(c, "select order_reminders_run(now())")[0][0] >= 1
    assert rem(due_order) == [(1, "FIRST_DAY", "SENT")]
    with app_conn() as c:
        c.exec_driver_sql("select set_config('app.worker', 'on', true)")
        with pytest.raises(DBAPIError) as e:
            run(c, "select order_reminders_run(now() + interval '10 years')")
        assert "clock" in str(e.value).lower()


# ------------------------------------------------------------------ duplicates and advisory locks ----------------------------------------------------------------------------

@pytest.mark.parametrize("fn", RUNNERS)
def test_repeated_execution_creates_no_duplicate_reminder_or_notification(client, world, due_order, two, fn):
    only(world, two)
    call(fn, user_id=world.office, role="OFFICE_STAFF")
    snap = snapshot()
    for _ in range(4):
        assert call(fn, user_id=world.admin, role="ADMIN") == 0
        assert call(fn, worker=True) == 0
    assert snapshot() == snap


@pytest.mark.parametrize("fn,table,col", [("order_reminders_run", "order_reminders", "order_id"), ("delivery_reminders_run", "delivery_reminders", "delivery_id")])
def test_overlapping_runtime_calls_create_one_reminder_the_advisory_lock_still_works(client, world, due_order, two, fn, table, col):
    only(world, two)
    out = []
    t = [threading.Thread(target=lambda: out.append(call(fn, worker=True))) for _ in range(6)]
    [x.start() for x in t]; [x.join() for x in t]
    assert osql(f"select count(*) from {table} where {col} in (:a, :b) and sequence = 1", a=due_order if fn.startswith("order") else two["dA"], b=due_order if fn.startswith("order") else two["dB"])[0][0] == 1
    assert sum(1 for n in out if n >= 1) == 1                                          # exactly one caller did the work
    held = osql("select count(*) from pg_locks where locktype = 'advisory'")[0][0]
    assert held == 0                                                                     # transaction-level locks: nothing is left held


def test_the_advisory_lock_still_makes_a_second_concurrent_runner_back_off(client, world, due_order):
    with app_conn(worker=True) as holder:
        holder.exec_driver_sql("select pg_advisory_xact_lock(hashtextextended('order_reminders_run', 0))")        # a run in progress holds the same key as the core
        assert call("order_reminders_run", worker=True) == 0                                                        # the second caller returns 0 and creates nothing
    assert rem(due_order) == []


# ------------------------------------------------------------------ existing data is untouched; the migration itself ---------------------------------------------------------------

def test_the_migration_does_not_read_or_rewrite_reminders_or_notifications(client, world, due_order):
    call("order_reminders_run", worker=True)
    before = snapshot()
    osql(_sql("0052_guard_reminder_runners.up.sql"))
    osql(_sql("0052_guard_reminder_runners.up.sql"))
    osql(_sql("0052_guard_reminder_runners.down.sql"))
    osql(_sql("0052_guard_reminder_runners.up.sql"))
    assert snapshot() == before


def test_0052_is_idempotent_reversible_and_the_down_reopens_the_hole_visibly(client, world, due_order):
    try:
        osql(_sql("0052_guard_reminder_runners.down.sql"))
        for fn in RUNNERS:
            assert osql("select to_regprocedure(:s) is null", s=f"public.{fn}_core(timestamptz)")[0][0] is True        # fully restored: no leftover core
            assert "pg_try_advisory_xact_lock" in osql("select prosrc from pg_proc where oid = cast(:s as regprocedure)", s=f"public.{fn}(timestamptz)")[0][0]
        call("order_reminders_run", "now() + interval '10 years'", user_id=world.cust_user1, role="CUSTOMER")            # DOWN = the pre-0052 behaviour, documented in the down file
        osql("delete from order_reminders where sent_at > now() + interval '1 day'")
    finally:
        osql(_sql("0052_guard_reminder_runners.up.sql"))
    assert "reminder clock" in denied("order_reminders_run", "now() + interval '10 years'", user_id=world.office, role="OFFICE_STAFF").lower()
    assert "SECURITY IMPLICATION" in _sql("0052_guard_reminder_runners.down.sql")


def test_up_self_heals_when_an_earlier_migration_puts_the_unguarded_body_back(client, world, due_order):
    """0044/0046/0047 use CREATE OR REPLACE: re-applying one would silently replace the wrapper. Re-running 0052 must restore the guard around that body."""
    for fn in RUNNERS:
        body = osql("select pg_get_functiondef(cast(:s as regprocedure))", s=f"public.{fn}_core(timestamptz)")[0][0]
        osql(body.replace(f"{fn}_core", fn, 1))                                           # what a re-run of the older migration does
        assert osql("select position('_core(' in prosrc) from pg_proc where oid = cast(:s as regprocedure)", s=f"public.{fn}(timestamptz)")[0][0] == 0
    osql(_sql("0052_guard_reminder_runners.up.sql"))
    for fn in RUNNERS:
        assert osql("select position('_core(' in prosrc) > 0 from pg_proc where oid = cast(:s as regprocedure)", s=f"public.{fn}(timestamptz)")[0][0] is True
        assert osql("select has_function_privilege('inaivo_app', cast(:s as regprocedure), 'execute')", s=f"public.{fn}_core(timestamptz)")[0][0] is False
    assert "reminder clock" in denied("delivery_reminders_run", "now() + interval '10 years'", worker=True).lower()
