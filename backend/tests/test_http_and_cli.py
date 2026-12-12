import json
import logging

import pytest

from app.cli import check_connection, create_admin
from app.core.config import get_settings
from app.core.logging import JsonFormatter, redact
from app.core.db import session_factory
from tests.conftest import OWNER_URL, PW, hdr, login, osql
from sqlalchemy import create_engine
from sqlalchemy.orm import Session


def test_security_headers_request_ids_and_cors(client):
    h = client.get("/api/v1/health").headers
    assert h["x-content-type-options"] == "nosniff" and h["x-frame-options"] == "DENY" and h["referrer-policy"] == "no-referrer"
    assert "frame-ancestors 'none'" in h["content-security-policy"] and h["cache-control"] == "no-store" and len(h["x-request-id"]) >= 8
    assert client.get("/api/v1/health", headers={"X-Request-ID": "trace-12345678"}).headers["x-request-id"] == "trace-12345678"
    assert client.get("/api/v1/health", headers={"X-Request-ID": "bad id\r\nX: y"}).headers["x-request-id"] != "bad id"
    ok = client.options("/api/v1/products", headers={"Origin": "http://localhost:5173", "Access-Control-Request-Method": "GET", "Access-Control-Request-Headers": "authorization"})
    assert ok.headers.get("access-control-allow-origin") == "http://localhost:5173"
    bad = client.options("/api/v1/products", headers={"Origin": "https://evil.example", "Access-Control-Request-Method": "GET"})
    assert "access-control-allow-origin" not in bad.headers


def test_errors_are_stable_and_never_echo_secrets(client):
    r = client.post("/api/v1/auth/login", json={"identifier": "x", "password": "super-secret-value"})
    assert r.status_code == 422 and "super-secret-value" not in r.text and r.json()["code"] == "VALIDATION_ERROR"
    r = client.get("/api/v1/nope")
    assert r.status_code == 404 and set(r.json()) >= {"code", "message", "requestId"}


def test_health_and_readiness_report_without_leaking_connection_details(client):
    h = client.get("/api/v1/health").json()
    assert h["status"] == "ok" and set(h["environment"]) == {"env", "database"} and h["environment"]["database"] in ("local", "remote")   # a label only: no host, user or URL
    ready = client.get("/api/v1/health/ready")
    assert ready.status_code == 200 and ready.json()["checks"] == {"database": "ok", "schema": "ok"} and ready.json()["storage"] in ("configured", "not_configured")
    assert ready.json()["environment"] == h["environment"]
    assert "postgresql" not in ready.text and "password" not in ready.text.lower() and "localhost" not in ready.text


def test_logs_redact_secrets_and_the_service_key_is_not_in_openapi(client):
    jwt_like = "eyJhbGciOiJIUzI1NiJ9.eyJzdWIiOiIxMjM0NTY3ODkwIn0.abcdefghijklmnop"
    assert redact({"password": "x", "Authorization": "Bearer y", "nested": {"refreshToken": "z", "gstin": "33AAAAA"}, "ok": 1}) == {
        "password": "[redacted]", "Authorization": "[redacted]", "nested": {"refreshToken": "[redacted]", "gstin": "[redacted]"}, "ok": 1}
    rec = logging.LogRecord("t", logging.INFO, "f", 1, f"token {jwt_like}", None, None)
    assert jwt_like not in json.loads(JsonFormatter().format(rec))["msg"]
    assert "test-service-key-not-real" not in client.get("/api/openapi.json").text


def test_request_logs_contain_no_credentials(client, world, caplog):
    with caplog.at_level(logging.INFO):
        login(client, world.users["admin"])
    text = " ".join(r.getMessage() + json.dumps(getattr(r, "fields", {})) for r in caplog.records)
    assert PW not in text and world.users["admin"] not in text


def test_admin_bootstrap_is_one_time_and_strict(world):
    engine = create_engine(OWNER_URL)
    with Session(engine) as s:
        with pytest.raises(RuntimeError, match="already exists"):
            create_admin(s, "Another", "9876543210", None, "a-very-long-password-1")
        with pytest.raises(ValueError, match="at least 6 characters"):
            create_admin(s, "Another", "9876543210", None, "short", allow_additional=True)
        with pytest.raises(ValueError, match="Phone"):
            create_admin(s, "Another", "abc", None, "a-very-long-password-1", allow_additional=True)
        u = create_admin(s, "Second Admin", "9" + "8" * 9, "second.admin@example.com", "a-very-long-password-1", allow_additional=True)
        assert osql("select role::text, password_hash from users where id = :i", i=u.id)[0][0] == "ADMIN"


