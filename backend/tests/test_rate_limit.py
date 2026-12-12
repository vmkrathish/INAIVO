"""Rate limiter configuration: RATE_LIMIT_ENABLED is genuinely honoured, forwarded headers are only believed from a configured trusted proxy,
429 responses have one shape, and the account lockout is unaffected."""
import pytest
from starlette.requests import Request

from app.core import ratelimit
from app.core.config import Settings, get_settings
from app.core.errors import AppError
from app.core.ratelimit import client_ip, configure, limiter, parse_networks
from tests.conftest import PW

LOGIN = "/api/v1/auth/login"
BAD = {"identifier": "9" + "2" * 9, "password": "wrong-password-1"}


@pytest.fixture(autouse=True)
def _restore():
    yield
    configure(False, "")          # the suite runs with the limiter off and no trusted proxy
    limiter.reset()


def req(peer, xff=None):
    headers = [(b"x-forwarded-for", xff.encode())] if xff is not None else []
    return Request({"type": "http", "method": "GET", "path": "/", "headers": headers, "client": (peer, 1234) if peer else None, "query_string": b""})


# ---- configuration is applied ---------------------------------------------------------------------------------------------------------------------------------

def test_default_is_enabled_and_no_proxy_is_trusted(monkeypatch):
    monkeypatch.delenv("RATE_LIMIT_ENABLED", raising=False)
    monkeypatch.delenv("TRUSTED_PROXY_CIDRS", raising=False)
    s = Settings(_env_file=None)
    assert s.rate_limit_enabled is True and s.trusted_proxy_cidrs == ""


def test_configure_off_never_limits(client):
    configure(False, "")
    limiter.reset()
    assert all(client.post(LOGIN, json=BAD).status_code == 401 for _ in range(12))


def test_enabled_limiter_stops_repeated_logins_with_a_consistent_429(client):
    configure(True, "")
    limiter.reset()
    codes = [client.post(LOGIN, json={**BAD, "identifier": f"9{i:09d}"}).status_code for i in range(12)]
    assert codes[:10] == [401] * 10 and codes[10:] == [429, 429]
    r = client.post(LOGIN, json=BAD)
    assert r.status_code == 429 and r.json()["code"] == "RATE_LIMITED" and set(r.json()) == {"code", "message", "requestId"}
    assert 1 <= int(r.headers["retry-after"]) <= 61


def test_invalid_bodies_are_counted_too(client):
    configure(True, "")
    limiter.reset()
    codes = [client.post(LOGIN, json={"nonsense": True}).status_code for _ in range(12)]
    assert codes[:10] == [422] * 10 and codes[10:] == [429, 429]


def test_account_lockout_still_works_with_the_limiter_off(client, world):
    configure(False, "")
    phone = world.users["salesman"]
    for _ in range(get_settings().login_max_failures):
        assert client.post(LOGIN, json={"identifier": phone, "password": "nope-nope-nope"}).status_code == 401
    r = client.post(LOGIN, json={"identifier": phone, "password": PW})
    assert r.status_code == 429 and r.json()["code"] == "ACCOUNT_LOCKED"


def test_create_app_applies_the_settings(monkeypatch):
    from app.main import create_app
    monkeypatch.setenv("RATE_LIMIT_ENABLED", "true")
    monkeypatch.setenv("TRUSTED_PROXY_CIDRS", "10.0.0.0/8")
    get_settings.cache_clear()
    try:
        create_app()
        assert limiter.enabled is True and ratelimit._trusted == parse_networks("10.0.0.0/8")
        monkeypatch.setenv("RATE_LIMIT_ENABLED", "false")
        get_settings.cache_clear()
        create_app()
        assert limiter.enabled is False
    finally:
        monkeypatch.undo()
        get_settings.cache_clear()


# ---- client address / trusted proxy ---------------------------------------------------------------------------------------------------------------------------

def test_headers_are_ignored_without_a_trusted_proxy():
    configure(True, "")
    assert client_ip(req("203.0.113.9", "1.2.3.4")) == "203.0.113.9"


def test_headers_are_ignored_from_an_untrusted_peer():
    configure(True, "10.0.0.0/8")
    assert client_ip(req("203.0.113.9", "1.2.3.4")) == "203.0.113.9"


def test_header_is_used_from_a_trusted_proxy():
    configure(True, "10.0.0.0/8")
    assert client_ip(req("10.1.2.3", "198.51.100.7")) == "198.51.100.7"


def test_spoofed_leftmost_entries_are_ignored():
    configure(True, "10.0.0.0/8")
    assert client_ip(req("10.1.2.3", "6.6.6.6, 198.51.100.7")) == "198.51.100.7"


def test_chain_of_trusted_proxies_is_skipped_right_to_left():
    configure(True, "10.0.0.0/8, 172.16.0.0/12")
    assert client_ip(req("10.1.2.3", "198.51.100.7, 172.16.0.5")) == "198.51.100.7"


def test_malformed_header_falls_back_to_the_peer():
    configure(True, "10.0.0.0/8")
    assert client_ip(req("10.1.2.3", "not-an-ip")) == "10.1.2.3"
    assert client_ip(req("10.1.2.3", "")) == "10.1.2.3"


def test_missing_peer_and_ipv6():
    configure(True, "fd00::/8")
    assert client_ip(req(None)) == "unknown"
    assert client_ip(req("fd00::1", "2001:db8::5")) == "2001:db8::5"


def test_an_invalid_cidr_is_an_error_not_silent_trust():
    with pytest.raises(ValueError):
        parse_networks("10.0.0.0/8, banana")


def test_two_users_behind_one_proxy_get_separate_counters():
    configure(True, "10.0.0.0/8")
    limiter.reset()
    first = client_ip(req("10.0.0.1", "198.51.100.1"))
    for _ in range(10):
        limiter.check(f"login:{first}", 10, 60)
    limiter.check(f"login:{client_ip(req('10.0.0.1', '198.51.100.2'))}", 10, 60)   # a different user is unaffected
    with pytest.raises(AppError) as e:
        limiter.check(f"login:{first}", 10, 60)
    assert e.value.status_code == 429
