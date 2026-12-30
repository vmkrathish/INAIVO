import uuid
from datetime import datetime, timedelta, timezone

import jwt

from app.core.config import get_settings
from app.core.ratelimit import limiter
from tests.conftest import PW, hdr, login, osql


def test_login_by_phone_and_by_email_and_identity_comes_from_the_database(client, world):
    by_phone = login(client, world.users["office"])
    email = osql("select email from users where id = :i", i=world.office)[0][0]
    by_email = login(client, email.upper())
    assert by_phone["user"]["role"] == by_email["user"]["role"] == "OFFICE_STAFF" and "agency:write" not in by_phone["user"]["permissions"]
    claims = jwt.decode(by_phone["accessToken"], options={"verify_signature": False})
    assert set(claims) >= {"sub", "fid", "exp"} and not {"role", "permissions", "tenantId"} & set(claims)
    assert client.get("/api/v1/auth/me", headers=hdr(by_phone["accessToken"])).json()["role"] == "OFFICE_STAFF"


def test_failures_do_not_reveal_whether_an_account_exists(client, world):
    a = client.post("/api/v1/auth/login", json={"identifier": world.users["admin"], "password": "wrong-password-1"})
    b = client.post("/api/v1/auth/login", json={"identifier": "9" + "0" * 9, "password": "wrong-password-1"})
    assert a.status_code == b.status_code == 401 and a.json()["message"] == b.json()["message"]


def test_account_locks_after_repeated_failures(client, world):
    phone = world.users["salesman"]
    for _ in range(get_settings().login_max_failures):
        assert client.post("/api/v1/auth/login", json={"identifier": phone, "password": "nope-nope-nope"}).status_code == 401
    r = client.post("/api/v1/auth/login", json={"identifier": phone, "password": PW})
    assert r.status_code == 429 and r.json()["code"] == "ACCOUNT_LOCKED"


def test_login_rate_limit_per_client(client):
    limiter.enabled = True
    limiter.reset()
    codes = [client.post("/api/v1/auth/login", json={"identifier": "9" + "1" * 9, "password": "wrong-password-1"}).status_code for _ in range(12)]
    assert codes[:10] == [401] * 10 and codes[10:] == [429, 429]


def test_refresh_tokens_rotate_and_reuse_ends_the_whole_session(client, world):
    s1 = login(client, world.users["admin"])
    r = client.post("/api/v1/auth/refresh", json={"refreshToken": s1["refreshToken"]})
    assert r.status_code == 200
    s2 = r.json()
    assert s2["refreshToken"] != s1["refreshToken"]
    assert client.get("/api/v1/auth/me", headers=hdr(s1["accessToken"])).status_code == 200  # still valid until it expires
    s2 = client.post("/api/v1/auth/refresh", json={"refreshToken": s2["refreshToken"]}).json()   # the replacement is used: the old one can never come back
    assert client.post("/api/v1/auth/refresh", json={"refreshToken": s1["refreshToken"]}).status_code == 401  # old token replayed: theft assumed
    assert client.get("/api/v1/auth/me", headers=hdr(s2["accessToken"])).status_code == 401  # the whole family is revoked at once
    assert client.post("/api/v1/auth/refresh", json={"refreshToken": s2["refreshToken"]}).status_code == 401
    assert osql("select count(*) from audit_logs where action = 'auth.refresh_reuse_detected' and entity_id = :u", u=world.admin)[0][0] == 1


def test_a_lost_refresh_answer_does_not_sign_anyone_out(client, world):
    s1 = login(client, world.users["admin"])
    refresh = lambda t: client.post("/api/v1/auth/refresh", json={"refreshToken": t})
    lost = refresh(s1["refreshToken"]).json()          # the server rotated, the phone never got this
    again = refresh(s1["refreshToken"])                # so it asks again with what it has
    assert again.status_code == 200
    assert client.get("/api/v1/auth/me", headers=hdr(again.json()["accessToken"])).status_code == 200
    assert refresh(lost["refreshToken"]).status_code == 401      # the unused replacement was retired
    assert refresh(again.json()["refreshToken"]).status_code == 200


def test_a_lost_answer_is_only_honoured_for_a_week(client, world):
    s1 = login(client, world.users["admin"])
    client.post("/api/v1/auth/refresh", json={"refreshToken": s1["refreshToken"]})
    osql("update refresh_tokens set revoked_at = now() - interval '8 days' where user_id = :u and replaced_by is not null", u=world.admin)
    assert client.post("/api/v1/auth/refresh", json={"refreshToken": s1["refreshToken"]}).status_code == 401


def test_logout_revokes_access_immediately(client, world):
    s = login(client, world.users["customer"] if "customer" in world.users else world.users["cust_user1"])
    assert client.post("/api/v1/auth/logout", headers=hdr(s["accessToken"])).status_code == 204
    assert client.get("/api/v1/auth/me", headers=hdr(s["accessToken"])).status_code == 401
    assert client.post("/api/v1/auth/refresh", json={"refreshToken": s["refreshToken"]}).status_code == 401


def test_forged_expired_and_tampered_tokens_are_rejected(client, world):
    tok = login(client, world.users["admin"])["accessToken"]
    claims = jwt.decode(tok, options={"verify_signature": False})
    s = get_settings()
    assert client.get("/api/v1/auth/me", headers=hdr(tok[:-3] + "abc")).status_code == 401
    assert client.get("/api/v1/auth/me", headers=hdr(jwt.encode(claims, "x" * 40, algorithm="HS256"))).status_code == 401
    assert client.get("/api/v1/auth/me", headers=hdr(jwt.encode({**claims, "exp": datetime.now(timezone.utc) - timedelta(minutes=1)}, s.jwt_secret, algorithm="HS256"))).status_code == 401
    assert client.get("/api/v1/auth/me", headers=hdr(jwt.encode(claims, key=None, algorithm="none"))).status_code == 401
    assert client.get("/api/v1/auth/me").status_code == 401
    # a validly signed token that claims admin rights is still only the user the database says it is
    office = login(client, world.users["office"])["accessToken"]
    c2 = {**jwt.decode(office, options={"verify_signature": False}), "role": "ADMIN", "permissions": ["agency:write"]}
    forged = jwt.encode(c2, s.jwt_secret, algorithm="HS256")
    assert client.put("/api/v1/agency/profile", headers=hdr(forged), json={}).status_code == 403


def test_suspended_users_are_locked_out_at_once(client, world):
    tok = login(client, world.users["salesman"])["accessToken"]
    osql("update users set status = 'SUSPENDED' where id = :i", i=world.salesman)
    assert client.get("/api/v1/auth/me", headers=hdr(tok)).status_code == 401
    assert client.post("/api/v1/auth/login", json={"identifier": world.users["salesman"], "password": PW}).status_code == 401


def test_passwords_and_refresh_tokens_are_never_stored_in_clear(client, world):
    s = login(client, world.users["admin"])
    assert osql("select password_hash from users where id = :i", i=world.admin)[0][0].startswith("$argon2id$")
    stored = [r[0] for r in osql("select token_hash from refresh_tokens where user_id = :i", i=world.admin)]
    assert s["refreshToken"] not in stored and all(len(h) == 64 for h in stored)


def test_device_tokens_follow_the_signed_in_account_and_go_on_logout(client, world):
    a, b = login(client, world.users["office"]), login(client, world.users["salesman"])
    body = {"token": "fcm-token-" + uuid.uuid4().hex, "platform": "android"}
    assert client.post("/api/v1/auth/devices", headers=hdr(a["accessToken"]), json=body).status_code == 204
    assert client.post("/api/v1/auth/devices", headers=hdr(b["accessToken"]), json=body).status_code == 204  # account switch moves it
    assert [str(r[0]) for r in osql("select user_id from device_tokens where fcm_token = :t", t=body["token"])] == [str(world.salesman)]
    client.post("/api/v1/auth/logout", headers=hdr(b["accessToken"]))
    assert osql("select count(*) from device_tokens where fcm_token = :t", t=body["token"])[0][0] == 0


def test_login_identifier_must_be_ten_digits_or_an_email_and_the_server_enforces_it(client, world):
    phone = world.users["admin"]
    for bad in [phone + "1", phone[:-1], "+91" + phone, "91 " + phone, phone[:5] + " " + phone[5:], phone[:5] + "-" + phone[5:], "abcdefghij", phone[:9] + "x", "٩" * 10, "a@b", "@b.com", "x@y"]:
        r = client.post("/api/v1/auth/login", json={"identifier": bad, "password": PW})
        assert r.status_code == 422, (bad, r.status_code)
    before = osql("select count(*) from audit_logs where action = 'auth.login_failed'")[0][0]
    assert client.post("/api/v1/auth/login", json={"identifier": phone + "1", "password": PW}).status_code == 422
    assert osql("select count(*) from audit_logs where action = 'auth.login_failed'")[0][0] == before   # rejected before any account lookup
    assert login(client, phone)["user"]["role"] == "ADMIN"                                                # a valid ten-digit number still signs in
    email = osql("select email from users where id = :i", i=world.office)[0][0]
    assert login(client, email)["user"]["role"] == "OFFICE_STAFF"                                         # and so does an email address
