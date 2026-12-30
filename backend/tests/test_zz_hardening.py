"""Security hardening: the real caller behind Render, the general limit, body size, and limiter memory."""
import time

from app.core.ratelimit import RateLimiter, client_ip, limiter
from app.security import passwords


class _Req:
    def __init__(self, headers, host="10.0.0.1"):
        self.headers, self.client = headers, type("C", (), {"host": host})()


def test_on_render_a_faked_forwarded_address_is_not_believed(monkeypatch):
    monkeypatch.setenv("RENDER", "true")
    req = _Req({"cf-connecting-ip": "203.0.113.9", "x-forwarded-for": "198.51.100.1"}, host="198.51.100.1")
    assert client_ip(req) == "203.0.113.9"
    monkeypatch.delenv("RENDER")
    assert client_ip(req) == "198.51.100.1"   # off Render the header is just something the caller sent


def test_quiet_callers_are_forgotten():
    r = RateLimiter()
    for i in range(50):
        r.check(f"x:{i}", 5, 60)
    r._swept -= 301
    for q in r._hits.values():
        q[0] = time.monotonic() - 1000
    r.check("x:new", 5, 60)
    assert len(r) == 1


def test_an_oversized_body_is_refused(client):
    r = client.post("/api/v1/auth/login", content=b"x" * 2_100_000, headers={"Content-Type": "application/json"})
    assert r.status_code == 413 and r.json()["code"] == "REQUEST_TOO_LARGE"
    chunked = client.post("/api/v1/auth/login", content=(b"x" * 100_000 for _ in range(30)), headers={"Content-Type": "application/json"})
    assert chunked.status_code in (400, 413)


def test_the_general_limit_answers_429_but_never_blocks_health(client, monkeypatch):
    limiter.enabled = True
    limiter.reset()
    try:
        codes = []
        import app.main as main
        settings = main.get_settings()
        monkeypatch.setattr(settings, "api_rate_limit_per_minute", 5)
        codes = [client.get("/api/v1/products").status_code for _ in range(8)]
        assert codes[:5] == [401] * 5 and codes[5:] == [429] * 3
        assert client.get("/api/v1/health").status_code == 200
    finally:
        limiter.enabled = False
        limiter.reset()


def test_passwords_still_verify_with_the_cap():
    h = passwords.hash_password("correct horse")
    assert passwords.verify_password(h, "correct horse") and not passwords.verify_password(h, "wrong")
