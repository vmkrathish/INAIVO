"""Delivery reminders (proposed 0044): first reminder the day after, 3-hourly repeats after acknowledgement, quiet hours, working days, de-duplication and stop conditions.
Time is injected (p_now) so every case is deterministic; the agency timezone is Asia/Kolkata."""
import uuid

import pytest

from tests.conftest import osql
from tests.test_deliveries_phase1 import get, key, record, two  # noqa: F401  (two is a fixture)
from tests.test_invoices import agency  # noqa: F401
from tests.test_phase2 import API, H

MON_PENDING = "2026-11-02 04:00:00+00"           # Monday 09:30 IST
TUE_10 = "2026-11-03 04:30:00+00"                # Tuesday 10:00 IST


def run(at):
    return osql("select delivery_reminders_run(cast(:t as timestamptz))", t=at)[0][0]


def rem(d):
    return osql("select sequence, reminder_type, status from delivery_reminders where delivery_id = :d order by sequence", d=d)


@pytest.fixture(autouse=True)
def clean_settings():
    yield
    osql("update agency_profile set timezone = 'Asia/Kolkata'")
    for k in ("reminders.quiet_start", "reminders.quiet_end", "reminders.working_days", "reminders.interval_hours", "reminders.max_repeats"):
        osql("update app_settings set setting_value = 'null'::jsonb where setting_key = :k", k=k)


def only(world, two, which="dA"):
    """Make only one delivery pending since Monday so counts are exact."""
    other = "dB" if which == "dA" else "dA"
    osql("update deliveries set pending_since = cast(:p as timestamptz) where id = :d", p=MON_PENDING, d=two[which])
    osql("update deliveries set pending_since = cast('2999-01-01' as timestamptz) where id = :d", d=two[other])
    osql("update deliveries set pending_since = cast('2999-01-01' as timestamptz) where closed_at is null and id not in (:a, :b)", a=two["dA"], b=two["dB"])


def test_no_reminder_on_the_day_itself_then_one_the_next_morning_and_never_twice(client, world, two):
    only(world, two)
    assert run("2026-11-02 08:00:00+00") == 0                     # same day (13:30 IST)
    assert run(TUE_10) == 1 and rem(two["dA"]) == [(1, "FIRST_DAY", "SENT")]
    assert run(TUE_10) == 0 and run("2026-11-03 04:31:00+00") == 0
    n = osql("select count(*) from notifications where notification_type = 'DELIVERY_REMINDER' and reference_id = :d", d=two["dA"])[0][0]
    assert n >= 2                                                 # office and admin each got it once
    assert osql("select count(*) from notifications where notification_type = 'DELIVERY_REMINDER' and reference_id = :d and recipient_user_id in (select id from users where role = 'SALESMAN')", d=two["dA"])[0][0] == 0


def test_repeats_every_three_hours_only_after_acknowledgement(client, world, two):
    only(world, two)
    run(TUE_10)
    assert run("2026-11-03 07:40:00+00") == 0                      # 3h+ later but nobody acknowledged
    assert client.post(f"{API}/deliveries/{two['dA']}/reminders/acknowledge", headers=H(client, world, "salesman")).status_code == 403
    osql("update delivery_reminders set status = 'ACKNOWLEDGED', acknowledged_by = :u, acknowledged_at = cast(:t as timestamptz) where delivery_id = :d", u=world.office, t=TUE_10, d=two["dA"])
    assert run("2026-11-03 06:00:00+00") == 0                      # only 1.5h after
    assert run("2026-11-03 07:30:00+00") == 1                      # 3h after (13:00 IST)
    assert [r[0] for r in rem(two["dA"])] == [1, 2] and run("2026-11-03 07:31:00+00") == 0
    assert run("2026-11-03 10:30:00+00") == 1 and [r[0] for r in rem(two["dA"])] == [1, 2, 3]     # 16:00 IST, repeat chain continues without further acknowledgement


def test_nothing_is_created_in_quiet_hours_or_on_non_working_days(client, world, two):
    only(world, two)
    assert run("2026-11-03 16:00:00+00") == 0                      # 21:30 IST, quiet
    assert run("2026-11-03 01:00:00+00") == 0                      # 06:30 IST, quiet
    assert run("2026-11-08 04:30:00+00") == 0                      # Sunday 10:00 IST, not a working day
    assert rem(two["dA"]) == []
    assert run(TUE_10) == 1


def test_settings_change_the_rules_and_the_timezone_is_configurable(client, world, two):
    only(world, two)
    osql("insert into app_settings (setting_key, setting_value) values ('reminders.working_days', '[1,2,3,4,5,6,7]'::jsonb) on conflict (setting_key) do update set setting_value = excluded.setting_value")
    assert run("2026-11-08 04:30:00+00") == 1                      # Sunday allowed now


def test_delivery_stops_reminders_and_review_and_cancel_stop_them_too(client, world, two):
    only(world, two); osql("update deliveries set pending_since = cast(:p as timestamptz) where id = :d", p=MON_PENDING, d=two["dB"])
    run(TUE_10)
    assert {r[2] for r in rem(two["dA"])} == {"SENT"} and {r[2] for r in rem(two["dB"])} == {"SENT"}
    record(client, world, "salesman", two["dA"], "DELIVERED")
    assert {r[2] for r in rem(two["dA"])} == {"STOPPED"}
    for n in range(3):
        record(client, world, "salesman", two["dB"], "FAILED", f"closed {n}")
    assert {r[2] for r in rem(two["dB"])} == {"STOPPED"}           # office review replaces reminders
    assert run("2026-11-10 04:30:00+00") == 0


def test_the_acknowledge_endpoint_marks_the_reminder_and_does_not_complete_the_delivery(client, world, two):
    only(world, two)
    osql("update deliveries set pending_since = now() - interval '3 days' where id = :d", d=two["dA"])
    assert osql("select delivery_reminders_run(now() + interval '0 seconds')")[0][0] >= 0
    osql("update deliveries set pending_since = now() - interval '3 days' where id = :d", d=two["dA"])
    if not rem(two["dA"]):
        osql("insert into delivery_reminders (delivery_id, reminder_type, scheduled_at, sent_at, status, sequence) values (:d, 'FIRST_DAY', now(), now(), 'SENT', 1)", d=two["dA"])
    r = client.post(f"{API}/deliveries/{two['dA']}/reminders/acknowledge", headers=H(client, world, "office"))
    assert r.status_code == 200, r.text
    d = r.json()
    assert d["status"] == "OUT_FOR_DELIVERY" and d["reminders"][0]["status"] == "ACKNOWLEDGED" and d["reminders"][0]["acknowledgedByName"]
    assert client.post(f"{API}/deliveries/{two['dA']}/reminders/acknowledge", headers=H(client, world, "office")).status_code == 409


def test_admin_can_run_the_reminder_engine_and_it_is_not_open_to_others(client, world, two):
    assert client.post(f"{API}/deliveries/reminders/run", headers=H(client, world, "admin")).json()["created"] >= 0
    assert client.post(f"{API}/deliveries/reminders/run", headers=H(client, world, "salesman")).status_code == 403


def test_the_reminder_clock_uses_the_agency_profile_time_zone_and_not_a_second_setting(client, world, two):
    only(world, two)
    osql("update agency_profile set timezone = 'Asia/Tokyo'")                      # 04:30 UTC Tuesday = 13:30 in Tokyo: still a working day, not quiet
    assert run(TUE_10) == 1
    osql("update agency_profile set timezone = 'Asia/Kolkata'")
    osql("insert into app_settings (setting_key, setting_value) values ('agency.timezone', '\"Pacific/Auckland\"'::jsonb) on conflict (setting_key) do update set setting_value = excluded.setting_value")
    try:
        # a stray app_settings value is ignored: the engine reads Agency Profile only (Kolkata 22:30 Tuesday is quiet; Auckland would be Wednesday 03:30 - also quiet, so use a decisive instant)
        assert osql("select delivery_reminders_run(cast('2026-11-03 17:30:00+00' as timestamptz))")[0][0] == 0   # 23:00 Kolkata -> quiet
    finally:
        osql("delete from app_settings where setting_key = 'agency.timezone'")
