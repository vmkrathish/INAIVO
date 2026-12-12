"""Rollback guards of 0044, 0046 and 0047 (Phase 9.4): each down script must REFUSE, and change nothing, while the data it would destroy exists. There is no override.
The shipped scripts are run with psql exactly as they are (default psql settings: no ON_ERROR_STOP), and the database is fingerprinted before and after."""
import os
import subprocess

import pytest

from tests.conftest import _owner, osql
from tests.test_deliveries_phase1 import key, record, two  # noqa: F401  (two is a fixture)
from tests.test_invoices import agency  # noqa: F401
from tests.test_order_reminders import _close_review, _fail_thrice, _free_the_vehicle, placed, run, TUE_10  # noqa: F401  (placed is a fixture)
from tests.test_payments_phase1 import _payments_workflow_unpaused  # noqa: F401  (autouse)

DIR = os.path.join(os.path.dirname(__file__), "..", "alembic", "proposed")
DOWNS = {"0044": "0044_delivery_workflow.down.sql", "0046": "0046_delivery_semantics.down.sql", "0047": "0047_order_reminders_redelivery.down.sql"}

TABLES = ["deliveries", "delivery_items", "delivery_attempts", "delivery_attempt_items", "delivery_events", "delivery_reminders", "order_reminders"]


def fingerprint():
    out = {}
    for t in TABLES:
        out[t] = tuple(osql(f"select count(*), coalesce(md5(string_agg(x::text, '|' order by x::text)), '') from {t} x")[0])
    out["columns"] = tuple(osql("select table_name, count(*) from information_schema.columns where table_name in ('deliveries', 'delivery_items', 'delivery_reminders') group by 1 order by 1"))
    out["functions"] = osql("select count(*), md5(string_agg(pg_get_functiondef(p.oid), '' order by p.oid::regprocedure::text)) from pg_proc p join pg_namespace n on n.oid = p.pronamespace "
                            "where n.nspname = 'public' and (p.proname like 'delivery\\_%' or p.proname like 'order\\_reminder%')")[0]
    return out


def psql_down(which, settings=()):
    url = _owner.url
    pre = "".join(f"select set_config('{k}', '{v}', false);\n" for k, v in settings)
    path = os.path.join(DIR, DOWNS[which])
    sql = pre + open(path, encoding="utf-8").read()
    r = subprocess.run(["psql", "-h", url.host or "localhost", "-p", str(url.port or 5432), "-U", url.username, "-d", url.database],
                       input=sql, env=dict(os.environ, PGPASSWORD=url.password or ""), capture_output=True, text=True, timeout=60)
    return r.stdout + r.stderr


def refused_and_unchanged(which, settings=()):
    before = fingerprint()
    out = psql_down(which, settings)
    assert f"{which} rollback refused" in out, out[-400:]
    assert fingerprint() == before, "the refused rollback changed the database"
    return out


ALL_SETTINGS = [("app.delivery_rollback_ok", "on"), ("app.payment_rollback_ok", "on"), ("app.role", "ADMIN"), ("app.auth", "on"), ("app.worker", "on")]


def test_0044_refuses_with_deliveries_on_a_dispatch(client, world, two):
    assert osql("select count(*) from deliveries where dispatch_id is not null")[0][0] >= 2
    out = refused_and_unchanged("0044")
    assert "linked to invoices or dispatches" in out


def test_0044_refuses_with_attempts_and_events_and_ignores_every_setting(client, world, two):
    assert record(client, world, "salesman", two["dA"], "FAILED", "no one home").status_code == 201
    assert osql("select count(*) from delivery_attempts")[0][0] >= 1 and osql("select count(*) from delivery_events")[0][0] >= 1
    refused_and_unchanged("0044")
    refused_and_unchanged("0044", ALL_SETTINGS)


def test_0046_refuses_after_a_delivery_was_closed_undelivered(client, world, two):
    _fail_thrice(client, world, two["dA"])
    _free_the_vehicle(client, world, two, two["dB"])
    _close_review(client, world, two["dA"])
    assert osql(f"select closure_kind from deliveries where id = '{two['dA']}'")[0][0] == "CLOSED_UNDELIVERED"
    out = refused_and_unchanged("0046")
    assert "closed deliveries exist" in out
    refused_and_unchanged("0046", ALL_SETTINGS)


def test_0046_refuses_with_a_delivered_delivery_too(client, world, two):
    """Even a plainly DELIVERED stop carries a closure kind; the column would be dropped, so the rollback refuses."""
    assert record(client, world, "salesman", two["dB"], "DELIVERED").status_code == 201
    assert osql(f"select closure_kind from deliveries where id = '{two['dB']}'")[0][0] == "DELIVERED"
    refused_and_unchanged("0046")


def test_0047_refuses_with_order_reminders(client, world, placed):
    run(TUE_10)
    assert osql("select count(*) from order_reminders")[0][0] >= 1
    out = refused_and_unchanged("0047")
    assert "order reminders" in out
    refused_and_unchanged("0047", ALL_SETTINGS)


def test_0047_refuses_with_a_redelivery_link(client, world, two):
    _fail_thrice(client, world, two["dA"])
    _free_the_vehicle(client, world, two, two["dB"])
    _close_review(client, world, two["dA"])
    from tests.test_dispatch import create
    assert create(client, world, [two["A"]["id"]], world.vehicle, key=key()).status_code == 201
    assert osql("select count(*) from deliveries where previous_delivery_id is not null")[0][0] >= 1
    out = refused_and_unchanged("0047")
    assert "re-delivery links" in out


@pytest.mark.parametrize("which", ["0044", "0046", "0047"])
def test_no_override_setting_is_mentioned_in_the_script(which):
    text = open(os.path.join(DIR, DOWNS[which]), encoding="utf-8").read()
    code = "\n".join(line for line in text.splitlines() if not line.lstrip().startswith("--"))
    assert "current_setting" not in code and "rollback_ok" not in code
    assert "\nbegin;\n" in ("\n" + code) and code.rstrip().endswith("commit;")
