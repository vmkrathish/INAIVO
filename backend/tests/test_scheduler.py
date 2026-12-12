"""The scheduled reminder endpoint: POST /api/v1/internal/reminders/run.

Protected by a shared secret, absent unless configured, idempotent under retries and overlapping calls, and the secret never reaches an app or a log."""
import logging
import pathlib
import threading

import pytest
from pydantic import SecretStr, ValidationError

from app.core.config import Settings, get_settings
from app.core.ratelimit import limiter
from tests.conftest import osql
from tests.test_order_reminders import clean_settings, placed, rem  # noqa: F401  (fixtures)
from tests.test_invoices import agency  # noqa: F401  (fixture)
from tests.test_phase2 import API, H

URL = f"{API}/internal/reminders/run"
SECRET = "test-only-scheduler-secret-0123456789-abcdefghij"      # not a real secret: used only against the disposable test database


@pytest.fixture
def secret(monkeypatch):
    monkeypatch.setattr(get_settings(), "scheduler_secret", SecretStr(SECRET))
    return SECRET


@pytest.fixture
def always_open():
    """No quiet hours and every day a working day, so the call (which uses the real clock) is not decided by when the suite happens to run."""
    for k, v in (("reminders.quiet_start", '"00:00"'), ("reminders.quiet_end", '"00:00"'), ("reminders.working_days", "[1,2,3,4,5,6,7]")):
        osql("insert into app_settings (setting_key, setting_value) values (:k, cast(:v as jsonb)) on conflict (setting_key) do update set setting_value = excluded.setting_value", k=k, v=v)
    yield


def call(client, token=SECRET):
    return client.post(URL, headers={"X-Scheduler-Token": token} if token else {})


def test_without_a_configured_secret_the_endpoint_does_not_exist(client, monkeypatch):
    monkeypatch.setattr(get_settings(), "scheduler_secret", None)
    assert call(client).status_code == 404
    assert call(client, "anything").status_code == 404


def test_a_missing_or_wrong_token_is_refused_and_does_nothing(client, secret, placed, always_open):
    assert call(client, None).status_code == 401
    assert call(client, "wrong-token").status_code == 401
    assert call(client, SECRET[:-1]).status_code == 401
    assert call(client, SECRET + "x").status_code == 401
    assert rem(placed["id"]) == []


def test_a_signed_in_user_or_the_token_in_the_wrong_place_cannot_use_it(client, world, secret, placed, always_open):
    for who in ("admin", "office", "salesman", "cust_user1"):
        assert client.post(URL, headers=H(client, world, who)).status_code == 401
    assert client.post(URL, headers={"Authorization": f"Bearer {SECRET}"}).status_code == 401
    assert client.post(f"{URL}?token={SECRET}").status_code == 401
    assert rem(placed["id"]) == []


def test_the_scheduler_token_opens_nothing_else(client, world, secret):
    h = {"X-Scheduler-Token": SECRET}
    assert client.get(f"{API}/deliveries", headers=h).status_code == 401
    assert client.post(f"{API}/deliveries/reminders/run", headers=h).status_code == 401
    assert client.get(f"{API}/settings", headers=h).status_code == 401


def test_a_valid_call_creates_the_due_reminder_once_and_a_retry_or_repeat_creates_nothing(client, secret, placed, always_open):
    o = placed["id"]
    first = call(client)
    assert first.status_code == 200, first.text
    assert first.json()["orders"] >= 1 and first.json()["created"] >= 1
    assert rem(o) == [(1, "FIRST_DAY", "SENT")]
    n = osql("select count(*) from notifications where reference_type = 'ORDER' and reference_id = :o", o=o)[0][0]
    assert n >= 2
    for _ in range(3):                                         # a client that retries, or a schedule that fires twice
        again = call(client)
        assert again.status_code == 200 and again.json()["orders"] == 0
    assert rem(o) == [(1, "FIRST_DAY", "SENT")]
    assert osql("select count(*) from notifications where reference_type = 'ORDER' and reference_id = :o", o=o)[0][0] == n


def test_overlapping_calls_create_one_reminder(client, secret, placed, always_open):
    results = []
    t = [threading.Thread(target=lambda: results.append(call(client).status_code)) for _ in range(5)]
    [x.start() for x in t]; [x.join() for x in t]
    assert results == [200] * 5
    assert rem(placed["id"]) == [(1, "FIRST_DAY", "SENT")]


def test_the_run_is_audited_without_a_person_only_when_it_created_something(client, secret, placed, always_open):
    before = osql("select count(*) from audit_logs where action = 'delivery.reminders_scheduled_run'")[0][0]
    assert call(client).status_code == 200
    mid = osql("select count(*), count(actor_user_id) from audit_logs where action = 'delivery.reminders_scheduled_run'")
    assert mid[0][0] == before + 1 and mid[0][1] == 0                      # one row, no actor: it was the schedule, not a person
    assert call(client).status_code == 200
    assert osql("select count(*) from audit_logs where action = 'delivery.reminders_scheduled_run'")[0][0] == before + 1


def test_quiet_hours_and_working_days_still_apply_to_a_scheduled_call(client, secret, placed):
    today = osql("select extract(isodow from now() at time zone 'Asia/Kolkata')::int")[0][0]
    other = today % 7 + 1                                                   # a working day that is not today
    osql("insert into app_settings (setting_key, setting_value) values ('reminders.working_days', cast(:v as jsonb)) on conflict (setting_key) do update set setting_value = excluded.setting_value", v=f"[{other}]")
    assert call(client).json()["created"] == 0
    assert rem(placed["id"]) == []


def test_repeated_wrong_guesses_are_rate_limited(client, secret):
    limiter.enabled = True
    limiter.reset()
    try:
        codes = [call(client, f"guess-{i}").status_code for i in range(40)]
    finally:
        limiter.enabled = False
        limiter.reset()
    assert codes[0] == 401 and 429 in codes


def test_the_secret_is_never_written_to_the_logs(client, secret, caplog):
    with caplog.at_level(logging.DEBUG):
        call(client)
        call(client, "wrong-token-value")
    assert SECRET not in caplog.text and "wrong-token-value" not in caplog.text


def test_the_secret_setting_must_be_strong_or_empty(monkeypatch):
    base = {"database_url": "postgresql+psycopg://inaivo_app:x@localhost/db", "jwt_secret": "j" * 40}
    assert Settings(**base, scheduler_secret="").scheduler_secret is None
    assert Settings(**base, scheduler_secret=SECRET).scheduler_secret.get_secret_value() == SECRET
    for weak in ("short", "replace-with-a-long-random-value-0123456789", "x" * 31):
        with pytest.raises(ValidationError):
            Settings(**base, scheduler_secret=weak)
    assert SECRET not in repr(Settings(**base, scheduler_secret=SECRET))     # a SecretStr: it does not print


def test_no_app_or_repository_file_contains_the_secret_or_its_name_outside_the_server_side_files():
    root = pathlib.Path(__file__).resolve().parents[2]
    allowed = {"backend/app/core/config.py", "backend/app/api/v1/internal.py", "backend/.env.example", "backend/tests/test_scheduler.py", ".github/workflows/reminders.yml"}
    hits = []
    for base in ("apps/web/src", "apps/mobile/lib", "packages", "backend/app", ".github", "backend/.env.example"):
        p = root / base
        files = [p] if p.is_file() else [f for f in p.rglob("*") if f.is_file() and f.suffix in {".ts", ".tsx", ".dart", ".py", ".yml", ".yaml", ".json", ".example"} and "node_modules" not in f.parts]
        for f in files:
            rel = str(f.relative_to(root))
            text = f.read_text(errors="ignore")
            if ("SCHEDULER_SECRET" in text or "scheduler_secret" in text or SECRET in text) and rel not in allowed:
                hits.append(rel)
    assert hits == []
    env = root / "backend/.env.example"
    line = [ln for ln in env.read_text().splitlines() if ln.startswith("SCHEDULER_SECRET")]
    assert line == ["SCHEDULER_SECRET="]                                    # the example file carries no value
