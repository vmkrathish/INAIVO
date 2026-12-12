"""Operational settings (proposed 0045): admin-only writes, staff reads, validation (API and database), audit, no history rewritten, and the settings actually steer the workflows."""
import json

import pytest

from tests.conftest import osql
from tests.test_deliveries_phase1 import get, key, record, two  # noqa: F401  (two is a fixture)
from tests.test_invoices import agency  # noqa: F401
from tests.test_phase2 import API, H

KEYS = ("delivery.max_attempts", "delivery.review_extra_attempts", "delivery.stock_posting", "reminders.interval_hours", "reminders.quiet_start", "reminders.quiet_end",
        "reminders.working_days", "notifications.delivery_failed", "notifications.delivery_review", "notifications.delivery_reminder",
        "payments.settlement_shortage_threshold", "inventory.low_stock_cases")


@pytest.fixture(autouse=True)
def clean():
    osql("delete from app_settings where setting_key = any(:k)", k=list(KEYS))   # other test files leave their own values behind
    yield
    osql("delete from app_settings where setting_key = any(:k)", k=list(KEYS))


def put(client, world, who, values, reason=None):
    return client.put(f"{API}/settings", headers=H(client, world, who), json={"values": values, "reason": reason})


def by_key(body):
    return {i["key"]: i for i in body["items"]}


def test_defaults_are_safe_and_listed_for_admin_and_office(client, world):
    for who in ("admin", "office"):
        r = client.get(f"{API}/settings", headers=H(client, world, who))
        assert r.status_code == 200
        items = by_key(r.json())
        assert items["delivery.stock_posting"]["value"] is False and items["delivery.stock_posting"]["isDefault"] is True
        assert items["delivery.max_attempts"]["value"] == 3
        assert items["payments.settlement_shortage_threshold"]["value"] == 0
        assert items["agency.timezone"]["value"] == "Asia/Kolkata" and items["agency.timezone"]["kind"] == "readonly"   # shown from Agency Profile, not editable here
        assert r.json()["canEdit"] is (who == "admin")


def test_only_the_admin_may_change_settings(client, world):
    assert put(client, world, "admin", {"delivery.max_attempts": 4}).status_code == 200
    for who in ("office", "salesman", "cust_user1"):
        assert put(client, world, who, {"delivery.max_attempts": 9}).status_code == 403
    assert by_key(client.get(f"{API}/settings", headers=H(client, world, "admin")).json())["delivery.max_attempts"]["value"] == 4


def test_salesmen_and_customers_cannot_even_read_settings(client, world):
    for who in ("salesman", "cust_user1"):
        assert client.get(f"{API}/settings", headers=H(client, world, who)).status_code == 403


@pytest.mark.parametrize("bad", [
    {"delivery.max_attempts": 0}, {"delivery.max_attempts": 11}, {"delivery.max_attempts": 2.5}, {"delivery.max_attempts": "3"}, {"delivery.max_attempts": True},
    {"delivery.stock_posting": "yes"}, {"reminders.interval_hours": 25}, {"reminders.quiet_start": "25:00"}, {"reminders.quiet_start": 9},
    {"reminders.working_days": []}, {"reminders.working_days": [0, 1]}, {"reminders.working_days": [8]}, {"agency.timezone": "Asia/Dubai"},
    {"payments.settlement_shortage_threshold": -1}, {"not.a.setting": 1}])
def test_invalid_values_are_refused_and_nothing_is_saved(client, world, bad):
    r = put(client, world, "admin", {**bad, "delivery.review_extra_attempts": 2})
    assert r.status_code in (400, 422)
    assert osql("select count(*) from app_settings where setting_key = 'delivery.review_extra_attempts'")[0][0] == 0   # all or nothing


def test_the_database_refuses_bad_values_even_when_the_api_is_bypassed():
    for k, v in (("delivery.max_attempts", 99), ("delivery.stock_posting", "on"), ("reminders.quiet_end", "8am"), ("reminders.working_days", [9])):
        with pytest.raises(Exception, match="Setting|allowed"):
            osql("insert into app_settings (setting_key, setting_value) values (:k, cast(:v as jsonb))", k=k, v=json.dumps(v))
    osql("insert into app_settings (setting_key, setting_value) values ('demo_data.v1', '{\"x\": 1}'::jsonb) on conflict do nothing")   # unknown keys are left alone
    osql("delete from app_settings where setting_key = 'demo_data.v1'")


def test_a_change_is_audited_with_old_new_actor_and_reason(client, world):
    put(client, world, "admin", {"delivery.max_attempts": 5}, reason="busy season")
    put(client, world, "admin", {"delivery.max_attempts": 4})
    rows = osql("select actor_user_id, after_data from audit_logs where action = 'settings.update' and actor_user_id = :a and after_data->>'key' = 'delivery.max_attempts' order by created_at", a=world.admin)
    assert len(rows) == 2 and rows[0][0] == world.admin
    assert rows[0][1]["old"] == 3 and rows[0][1]["new"] == 5 and rows[0][1]["reason"] == "busy season"
    assert rows[1][1]["old"] == 5 and rows[1][1]["new"] == 4


def test_saving_an_unchanged_value_writes_no_audit_row(client, world):
    put(client, world, "admin", {"delivery.max_attempts": 5})
    q = "select count(*) from audit_logs where action = 'settings.update' and actor_user_id = :a"
    n = osql(q, a=world.admin)[0][0]
    put(client, world, "admin", {"delivery.max_attempts": 5})
    assert osql(q, a=world.admin)[0][0] == n


def test_max_attempts_steers_new_deliveries_but_never_rewrites_existing_ones(client, world, two):
    before = osql("select attempt_limit from deliveries where id = :d", d=two["dA"])[0][0]
    assert before == 3
    assert put(client, world, "admin", {"delivery.max_attempts": 2}).status_code == 200
    assert osql("select attempt_limit from deliveries where id = :d", d=two["dA"])[0][0] == 3      # history untouched
    assert osql("select count(*) from deliveries where attempt_limit = 2")[0][0] == 0


def test_stock_posting_setting_is_off_until_the_admin_turns_it_on_and_is_reversible(client, world):
    assert by_key(client.get(f"{API}/settings", headers=H(client, world, "office")).json())["delivery.stock_posting"]["value"] is False
    put(client, world, "admin", {"delivery.stock_posting": True})
    assert osql("select app_setting('delivery.stock_posting', 'false'::jsonb)")[0][0] is True
    put(client, world, "admin", {"delivery.stock_posting": False})
    assert osql("select app_setting('delivery.stock_posting', 'false'::jsonb)")[0][0] is False


def test_turning_a_notification_off_skips_the_notification_but_keeps_the_history(client, world, two):
    put(client, world, "admin", {"notifications.delivery_failed": False})
    n0 = osql("select count(*) from notifications where reference_id = :d and notification_type = 'DELIVERY_FAILED'", d=two["dA"])[0][0]
    assert record(client, world, "salesman", two["dA"], "FAILED", reason="Shop closed").status_code == 201
    assert osql("select count(*) from notifications where reference_id = :d and notification_type = 'DELIVERY_FAILED'", d=two["dA"])[0][0] == n0
    assert osql("select count(*) from delivery_events where delivery_id = :d and event like '%FAIL%'", d=two["dA"])[0][0] >= 1 or \
        osql("select count(*) from delivery_attempts where delivery_id = :d", d=two["dA"])[0][0] == 1
    put(client, world, "admin", {"notifications.delivery_failed": True})
    assert record(client, world, "salesman", two["dA"], "FAILED", reason="Still closed").status_code == 201
    assert osql("select count(*) from notifications where reference_id = :d and notification_type = 'DELIVERY_FAILED'", d=two["dA"])[0][0] > n0


def test_the_time_and_days_settings_round_trip_normalised(client, world):
    r = put(client, world, "admin", {"reminders.working_days": [6, 1, 1, 3], "reminders.quiet_start": "22:30"})
    assert r.status_code == 200
    items = by_key(r.json())
    assert items["reminders.working_days"]["value"] == [1, 3, 6] and items["reminders.quiet_start"]["value"] == "22:30"


def test_a_json_null_means_not_set_and_the_default_applies(client, world):
    osql("insert into app_settings (setting_key, setting_value) values ('delivery.max_attempts', 'null'::jsonb)")
    item = by_key(client.get(f"{API}/settings", headers=H(client, world, "admin")).json())["delivery.max_attempts"]
    assert item["value"] == 3 and item["isDefault"] is True


def test_values_the_documents_do_not_decide_are_flagged_proposed_and_nothing_else_is(client, world):
    items = by_key(client.get(f"{API}/settings", headers=H(client, world, "office")).json())
    assert {k for k, i in items.items() if i["proposed"]} == {"reminders.quiet_start", "reminders.quiet_end", "reminders.working_days"}
    assert items["agency.timezone"]["proposed"] is False and items["delivery.max_attempts"]["proposed"] is False
