"""The local production-data replica workflow must be unable to reach the hosted environment (no database needed)."""
import importlib.util
import os

import pytest

from app.core.replica_guard import ReplicaGuardError, assert_local_replica_url, assert_replica_environment

HERE = os.path.dirname(__file__)
BUILD = os.path.join(HERE, "..", "scripts", "replica_build.py")

GOOD = [
    "postgresql+psycopg://inaivo_owner:owner_pw@localhost:5432/inaivo_replica",
    "postgresql+psycopg://inaivo_app:app_pw@127.0.0.1:5432/inaivo_replica",
    "postgresql://rathish@localhost:5432/inaivo_replica",
    "postgresql+psycopg://inaivo_app:app_pw@[::1]:5432/inaivo_replica_2",
    "postgresql:///inaivo_replica",                       # unix socket
]
BAD = {
    "pooler": "postgresql://inaivo_app.projectref:secret@aws-1-ap-northeast-2.pooler.supabase.com:6543/postgres",
    "direct supabase": "postgresql://postgres:secret@db.example.supabase.co:5432/inaivo_replica",
    "project ref in a local-looking url": "postgresql://inaivo_app:x@localhost:5432/inaivo_replica?options=kkelgkxcabujmqmqhxta",
    "render host": "postgresql://u:p@dpg-abc.onrender.com:5432/inaivo_replica",
    "remote host, replica name": "postgresql://u:p@10.0.0.7:5432/inaivo_replica",
    "other cloud host": "postgresql://u:p@mydb.amazonaws.com:5432/inaivo_replica",
    "local host, production-like role": "postgresql://postgres:p@localhost:5432/inaivo_replica",
    "local host, pooler-style role": "postgresql://inaivo_app.abcdef:p@localhost:5432/inaivo_replica",
    "test database is not a replica": "postgresql+psycopg://inaivo_owner:owner_pw@localhost:5432/inaivo_test",
    "the default database": "postgresql://rathish@localhost:5432/postgres",
    "empty": "",
    "not postgres": "mysql://u:p@localhost/inaivo_replica",
}


@pytest.mark.parametrize("url", GOOD)
def test_local_replica_urls_are_accepted(url):
    assert_local_replica_url(url)


@pytest.mark.parametrize("label", sorted(BAD))
def test_hosted_or_non_replica_urls_are_refused(label):
    with pytest.raises(ReplicaGuardError):
        assert_local_replica_url(BAD[label])


def test_refusal_message_never_carries_the_password_or_the_full_url():
    secret = "S3cr3t-Passw0rd"
    with pytest.raises(ReplicaGuardError) as e:
        assert_local_replica_url(f"postgresql://u:{secret}@db.example.supabase.co:5432/postgres")
    assert secret not in str(e.value) and "supabase.co" not in str(e.value)
    with pytest.raises(ReplicaGuardError) as e:
        assert_local_replica_url(f"postgresql://u:{secret}@10.1.2.3:5432/inaivo_replica")
    assert secret not in str(e.value)


def test_environment_gate_refuses_production_and_any_hosted_url():
    ok = GOOD[0]
    assert_replica_environment({"ENV": "development"}, urls=[ok])
    with pytest.raises(ReplicaGuardError):
        assert_replica_environment({"ENV": "production"}, urls=[ok])
    with pytest.raises(ReplicaGuardError):
        assert_replica_environment({"ENV": "development"}, urls=[ok, BAD["pooler"]])


def test_the_build_script_only_ever_targets_the_local_replica():
    spec = importlib.util.spec_from_file_location("replica_build", BUILD)
    m = importlib.util.module_from_spec(spec)
    spec.loader.exec_module(m)
    for url in (m.OWNER_URL, m.APP_URL, m.SUPER_DSN):
        assert_local_replica_url(url)
    assert m.DB.startswith("inaivo_replica")
    src = open(BUILD, encoding="utf-8").read()
    for marker in ("supabase.co", "pooler", "onrender", "SUPABASE_SERVICE_ROLE_KEY=os.environ"):
        assert marker not in src.replace('SUPABASE_URL="", SUPABASE_SERVICE_ROLE_KEY=""', "")
    # the guard runs before the first database operation
    body = src[src.index("def build("):]
    assert body.index("assert_local_replica_url") < body.index("drop database")


def test_the_replica_api_script_refuses_non_local_databases_and_production_secrets():
    sh = open(os.path.join(HERE, "..", "scripts", "run_local_api.sh"), encoding="utf-8").read()
    assert "Refusing to run: the database must be on localhost." in sh
    assert 'export DATABASE_URL="postgresql+psycopg://inaivo_app:app_pw@localhost:5432/${DB_NAME}"' in sh
    assert 'SUPABASE_URL="" SUPABASE_SERVICE_ROLE_KEY=""' in sh      # no storage credentials unless explicitly opted in
    assert 'export SCHEDULER_SECRET=""' in sh and "export ENV=development" in sh
