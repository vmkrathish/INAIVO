import pytest

from app.core.db import refuse_unintended_remote_database as guard

REMOTE = "postgresql+psycopg://inaivo_app.ref:secretpw@aws-0.pooler.example.com:6543/postgres"


@pytest.fixture(autouse=True)
def _clean(monkeypatch):
    monkeypatch.delenv("RENDER", raising=False)
    monkeypatch.delenv("INAIVO_ALLOW_REMOTE_DB", raising=False)


def test_development_and_test_refuse_a_remote_database_without_leaking_credentials():
    for env in ("development", "test"):
        with pytest.raises(RuntimeError) as e:
            guard(env, REMOTE)
        assert "pooler.example.com" in str(e.value) and "secretpw" not in str(e.value) and "inaivo_app" not in str(e.value)


def test_local_databases_production_render_and_the_explicit_override_are_allowed(monkeypatch):
    for url in ("postgresql+psycopg://u:p@localhost/inaivo_ui", "postgresql://u:p@127.0.0.1:5432/x", "postgresql:///inaivo_ui"):
        guard("development", url)
    guard("production", REMOTE)
    monkeypatch.setenv("RENDER", "true")
    guard("development", REMOTE)
    monkeypatch.delenv("RENDER")
    monkeypatch.setenv("INAIVO_ALLOW_REMOTE_DB", "1")
    guard("development", REMOTE)
