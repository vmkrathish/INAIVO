"""Continue with Google: the backend verifies a Firebase ID token, then signs an EXISTING INAIVO user in. Real Postgres, Google's library mocked at the edge."""
import time
import uuid

import pytest

from app.core.config import get_settings
from app.security import google as google_mod
from app.security.google import GoogleIdentity
from tests.conftest import hdr, login, osql

TOKEN = "x" * 120  # the endpoint only checks length; verification is patched (or exercised through google_mod below)


@pytest.fixture(autouse=True)
def configured(monkeypatch):
    monkeypatch.setattr(get_settings(), "firebase_project_id", "inaivo-2006")


def as_google(monkeypatch, email, subject=None):
    ident = GoogleIdentity(subject=subject or "g-" + uuid.uuid4().hex, email=email, name="Someone")
    monkeypatch.setattr("app.services.auth.verify_google_id_token", lambda t: ident)
    return ident


def go(client, **kw):
    return client.post("/api/v1/auth/google", json={"idToken": TOKEN, **kw})


def email_of(world, who):
    return osql("select email from users where id = :i", i=getattr(world, who))[0][0]


def test_existing_account_signs_in_and_is_linked_with_its_own_role(client, world, monkeypatch):
    ident = as_google(monkeypatch, email_of(world, "office"))
    r = go(client)
    assert r.status_code == 200, r.text
    body = r.json()
    assert body["user"]["role"] == "OFFICE_STAFF" and body["user"]["id"] == str(world.office)
    assert osql("select provider, subject from user_identities where user_id = :u", u=world.office) == [("google", ident.subject)]
    me = client.get("/api/v1/auth/me", headers=hdr(body["accessToken"]))
    assert me.status_code == 200 and me.json()["role"] == "OFFICE_STAFF"


def test_google_never_creates_an_account_or_grants_admin(client, world, monkeypatch):
    before = osql("select count(*) from users")[0][0]
    as_google(monkeypatch, "stranger." + uuid.uuid4().hex[:6] + "@example.com")
    r = go(client)
    assert r.status_code == 403 and r.json()["code"] == "GOOGLE_ACCOUNT_NOT_AUTHORIZED"
    assert osql("select count(*) from users")[0][0] == before


def test_second_sign_in_uses_the_link_not_a_new_account_even_if_the_email_changes(client, world, monkeypatch):
    ident = as_google(monkeypatch, email_of(world, "salesman"))
    first = go(client).json()
    osql("update users set email = :e where id = :u", e="renamed." + uuid.uuid4().hex[:6] + "@example.com", u=world.salesman)
    again = go(client)
    assert again.status_code == 200 and again.json()["user"]["id"] == first["user"]["id"]
    assert osql("select count(*) from user_identities where subject = :s", s=ident.subject)[0][0] == 1


def test_password_login_still_works_for_a_google_linked_account(client, world, monkeypatch):
    as_google(monkeypatch, email_of(world, "admin"))
    assert go(client).status_code == 200
    assert login(client, world.users["admin"])["user"]["role"] == "ADMIN"


def test_inactive_account_is_refused(client, world, monkeypatch):
    osql("update users set status = 'INACTIVE' where id = :u", u=world.cust_user1)
    as_google(monkeypatch, email_of(world, "cust_user1"))
    r = go(client)
    assert r.status_code == 403 and r.json()["code"] == "GOOGLE_ACCOUNT_NOT_AUTHORIZED"
    assert osql("select count(*) from user_identities where user_id = :u", u=world.cust_user1)[0][0] == 0


def test_an_account_already_linked_to_another_google_account_is_not_taken_over(client, world, monkeypatch):
    email = email_of(world, "cust_user2")
    as_google(monkeypatch, email, subject="owner-google-id")
    assert go(client).status_code == 200
    as_google(monkeypatch, email, subject="someone-else-with-same-email")
    r = go(client)
    assert r.status_code == 409 and r.json()["code"] == "GOOGLE_ACCOUNT_CONFLICT"


def test_one_google_account_cannot_be_linked_to_two_users(client, world, monkeypatch):
    as_google(monkeypatch, email_of(world, "office"), subject="shared-google-id")
    assert go(client).status_code == 200
    osql("update users set email = null where id = :u", u=world.office)   # the email no longer matches; only the link can find the account
    again = go(client)
    assert again.status_code == 200 and again.json()["user"]["id"] == str(world.office)
    with pytest.raises(Exception):
        osql("insert into user_identities (user_id, provider, subject) values (:u, 'google', 'shared-google-id')", u=world.admin)


def test_temporary_password_accounts_must_set_a_password_first(client, world, monkeypatch):
    osql("update users set must_change_password = true where id = :u", u=world.cust_user1)
    as_google(monkeypatch, email_of(world, "cust_user1"))
    r = go(client)
    assert r.status_code == 403 and r.json()["code"] == "GOOGLE_PASSWORD_SETUP_REQUIRED"


def test_a_session_from_google_refreshes_and_logs_out_like_any_other(client, world, monkeypatch):
    as_google(monkeypatch, email_of(world, "admin"))
    s = go(client).json()
    r = client.post("/api/v1/auth/refresh", json={"refreshToken": s["refreshToken"]})
    assert r.status_code == 200
    s2 = r.json()
    assert client.post("/api/v1/auth/logout", headers=hdr(s2["accessToken"])).status_code == 204
    assert client.post("/api/v1/auth/refresh", json={"refreshToken": s2["refreshToken"]}).status_code == 401
    assert go(client).status_code == 200   # signing in again works


def test_not_configured_server_says_so(client, world, monkeypatch):
    monkeypatch.setattr(get_settings(), "firebase_project_id", None)
    r = go(client)
    assert r.status_code == 503 and r.json()["code"] == "GOOGLE_NOT_CONFIGURED"


def test_bad_request_shapes(client):
    assert client.post("/api/v1/auth/google", json={}).status_code == 422
    assert client.post("/api/v1/auth/google", json={"idToken": "short"}).status_code == 422


def test_audit_trail_records_link_and_login(client, world, monkeypatch):
    as_google(monkeypatch, email_of(world, "office"))
    go(client)
    actions = {a for (a,) in osql("select action from audit_logs where actor_user_id = :u", u=world.office)}
    assert {"auth.google_linked", "auth.google_login"} <= actions


# ---- the verifier itself (Google's library mocked, our checks real) ----------------------------------------------------------------------------------

def claims(**over):
    c = {"iss": "https://securetoken.google.com/inaivo-2006", "aud": "inaivo-2006", "sub": "firebase-uid", "email": "Person@Example.com", "email_verified": True,
         "name": "Person", "iat": time.time(), "firebase": {"sign_in_provider": "google.com", "identities": {"google.com": ["1234567890"]}}}
    c.update(over)
    return c


def verifier(monkeypatch, value):
    def fake(token, request, audience=None, clock_skew_in_seconds=0):
        assert audience == "inaivo-2006"
        if isinstance(value, Exception):
            raise value
        return value
    monkeypatch.setattr(google_mod.google_id_token, "verify_firebase_token", fake)


def test_verifier_accepts_a_valid_google_token_and_lowercases_the_email(monkeypatch):
    verifier(monkeypatch, claims())
    ident = google_mod.verify_google_id_token(TOKEN)
    assert ident.subject == "1234567890" and ident.email == "person@example.com"


@pytest.mark.parametrize("bad", [
    claims(iss="https://securetoken.google.com/other-project"), claims(aud="other-project"), claims(email_verified=False),
    claims(email=None), claims(iat=time.time() - 3600),
    claims(firebase={"sign_in_provider": "password", "identities": {"email": ["a@b.c"]}}),
    claims(firebase={"sign_in_provider": "google.com", "identities": {}}),
])
def test_verifier_rejects_tokens_that_are_not_a_fresh_verified_google_sign_in_for_this_project(monkeypatch, bad):
    verifier(monkeypatch, bad)
    with pytest.raises(Exception) as e:
        google_mod.verify_google_id_token(TOKEN)
    assert getattr(e.value, "status_code", None) == 401


def test_verifier_rejects_a_token_google_cannot_verify(monkeypatch):
    verifier(monkeypatch, ValueError("Token expired"))
    with pytest.raises(Exception) as e:
        google_mod.verify_google_id_token(TOKEN)
    assert e.value.status_code == 401


def test_verifier_reports_google_being_unreachable_as_503(monkeypatch):
    from google.auth import exceptions as ge
    verifier(monkeypatch, ge.TransportError("down"))
    with pytest.raises(Exception) as e:
        google_mod.verify_google_id_token(TOKEN)
    assert e.value.status_code == 503
