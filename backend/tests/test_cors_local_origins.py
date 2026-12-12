"""`flutter run -d chrome` serves the app on a random localhost port. Outside production the API must answer that origin's preflight and nothing else that is not local."""
import re

from app.main import LOCAL_ORIGIN_REGEX

_HEADERS = {"Access-Control-Request-Method": "POST", "Access-Control-Request-Headers": "authorization,content-type"}


def test_regex_accepts_only_plain_http_localhost_with_a_port():
    ok = ["http://localhost:51234", "http://localhost:5174", "http://127.0.0.1:8080"]
    bad = ["http://localhost.evil.com", "http://localhost:5174.evil.com", "https://localhost:5174", "http://evil.com:5174", "http://localhost", "http://localhost:99999999",
           "http://notlocalhost:5174", "http://127.0.0.1.evil.com:80"]
    assert all(re.match(LOCAL_ORIGIN_REGEX, o) for o in ok)
    assert not any(re.match(LOCAL_ORIGIN_REGEX, o) for o in bad)


def test_preflight_from_a_random_flutter_web_port_is_allowed_in_development(client):
    r = client.options("/api/v1/auth/login", headers={"Origin": "http://localhost:61234", **_HEADERS})
    assert r.status_code == 200 and r.headers.get("access-control-allow-origin") == "http://localhost:61234"


def test_preflight_from_a_foreign_origin_is_not_allowed(client):
    for origin in ("https://evil.example", "http://localhost.evil.com"):
        r = client.options("/api/v1/auth/login", headers={"Origin": origin, **_HEADERS})
        assert "access-control-allow-origin" not in r.headers, origin
