"""Admin-managed password reset requests: generic public answers, one active request, admin-only handling, one-time short-lived code,
the password changes only after a successful redemption, and Google sign-in is gone."""
import uuid
from datetime import timedelta

from tests.conftest import PW, hdr, login, osql
from tests.test_admin_features import H  # noqa: F401

BASE = "/api/v1/auth/password-reset-requests"
ADMIN = "/api/v1/password-reset-requests"
NEW_PW = "My-Own-Secret-77"


def _uid(world, who):
    return osql("select id from users where phone = :p", p=world.users[who])[0][0]


def _email(world, who):
    return osql("select email from users where phone = :p", p=world.users[who])[0][0]


def _request(client, **body):
    return client.post(BASE, json=body)


def _rows(world, who):
    return osql("select status, requested_phone, requested_email from password_reset_requests where user_id = :u order by requested_at", u=_uid(world, who))


def _pending_id(client, world, who="salesman"):
    return str(osql("select id from password_reset_requests where user_id = :u and status in ('PENDING','APPROVED')", u=_uid(world, who))[0][0])


def _approve(client, world, rid, who="admin", notes="verified by phone"):
    return client.post(f"{ADMIN}/{rid}/approve", headers=H(client, world, who), json={"adminNotes": notes})


def _complete(client, world, code, who="salesman", pw=NEW_PW, ident=None):
    return client.post("/api/v1/auth/password-reset/complete", json={"identifier": ident or world.users[who], "code": code, "newPassword": pw})


def test_google_sign_in_is_gone(client):
    assert client.post("/api/v1/auth/google", json={"idToken": "x" * 120}).status_code in (404, 405)
    from app.main import app
    assert not [r.path for r in app.routes if "google" in getattr(r, "path", "").lower()]


def test_request_by_phone_and_by_email_is_generic_and_recorded(client, world):
    r = _request(client, phone=world.users["salesman"])
    assert r.status_code == 202 and "submitted successfully" in r.json()["message"]
    assert _rows(world, "salesman")[0][0] == "PENDING"
    r2 = _request(client, email=_email(world, "office").upper())
    assert r2.status_code == 202 and r2.json() == r.json()
    row = _rows(world, "office")[0]
    assert row[0] == "PENDING" and row[2] == _email(world, "office")


def test_both_fields_must_belong_to_the_same_account(client, world):
    ok = _request(client, phone=world.users["salesman"], email=_email(world, "salesman"))
    assert ok.status_code == 202 and len(_rows(world, "salesman")) == 1
    mixed = _request(client, phone=world.users["office"], email=_email(world, "admin"))
    assert mixed.status_code == 202 and mixed.json() == ok.json()           # same answer, nothing created
    assert _rows(world, "office") == [] and _rows(world, "admin") == []


def test_unknown_account_gets_the_same_generic_answer(client, world):
    known = _request(client, phone=world.users["salesman"])
    unknown = _request(client, phone="9" + "".join(str(uuid.uuid4().int % 10) for _ in range(9)))
    assert unknown.status_code == known.status_code == 202 and unknown.json() == known.json()
    unk_mail = _request(client, email=f"nobody-{uuid.uuid4().hex[:6]}@example.com")
    assert unk_mail.status_code == 202 and unk_mail.json() == known.json()


def test_malformed_input_is_rejected(client):
    assert _request(client).status_code == 422
    assert _request(client, phone="", email="  ").status_code == 422
    assert _request(client, phone="12345").status_code == 422
    assert _request(client, phone="98765abcde").status_code == 422
    assert _request(client, email="not-an-email").status_code == 422
    assert _request(client, phone="9876543210", extra="x").status_code == 422


def test_duplicate_active_request_is_prevented_without_telling_anyone(client, world):
    first = _request(client, phone=world.users["salesman"])
    second = _request(client, phone=world.users["salesman"])
    assert first.status_code == second.status_code == 202 and first.json() == second.json()
    assert len(_rows(world, "salesman")) == 1


def test_inactive_account_creates_no_request(client, world):
    osql("update users set status = 'INACTIVE' where id = :u", u=_uid(world, "salesman"))
    assert _request(client, phone=world.users["salesman"]).status_code == 202
    assert _rows(world, "salesman") == []


def test_public_request_never_changes_a_password(client, world):
    before = osql("select password_hash from users where id = :u", u=_uid(world, "salesman"))[0][0]
    _request(client, phone=world.users["salesman"])
    assert osql("select password_hash from users where id = :u", u=_uid(world, "salesman"))[0][0] == before
    assert login(client, world.users["salesman"])["accessToken"]


def test_rate_limit_applies(client, world):
    from app.core.ratelimit import limiter
    limiter.enabled = True
    try:
        limiter.reset()
        codes = [_request(client, phone=world.users["salesman"]).status_code for _ in range(7)]
    finally:
        limiter.reset()
        limiter.enabled = False
    assert codes[:5] == [202] * 5 and 429 in codes[5:]


def test_only_an_admin_can_list_count_or_decide(client, world):
    _request(client, phone=world.users["salesman"])
    rid = _pending_id(client, world)
    for who in ("office", "salesman", "cust_user1"):
        h = H(client, world, who)
        assert client.get(ADMIN, headers=h).status_code == 403
        assert client.get(f"{ADMIN}/count", headers=h).status_code == 403
        assert client.post(f"{ADMIN}/{rid}/approve", headers=h, json={}).status_code == 403
        assert client.post(f"{ADMIN}/{rid}/reject", headers=h, json={}).status_code == 403
    assert client.get(ADMIN).status_code == 401


def test_admin_sees_pending_requests_and_count(client, world):
    _request(client, phone=world.users["salesman"])
    h = H(client, world, "admin")
    assert client.get(f"{ADMIN}/count", headers=h).json()["pending"] >= 1
    rows = [r for r in client.get(f"{ADMIN}?status=PENDING", headers=h).json() if r["userId"] == str(_uid(world, "salesman"))]
    assert len(rows) == 1 and rows[0]["status"] == "PENDING" and rows[0]["requestedPhone"] == world.users["salesman"] and rows[0]["role"] == "SALESMAN"
    assert "password" not in str(rows[0]).lower() and "hash" not in str(rows[0]).lower()
    assert client.get(f"{ADMIN}?status=BOGUS", headers=h).status_code == 400


def test_approve_issues_a_code_but_does_not_change_the_password(client, world):
    _request(client, phone=world.users["salesman"])
    rid = _pending_id(client, world)
    before = osql("select password_hash from users where id = :u", u=_uid(world, "salesman"))[0][0]
    r = _approve(client, world, rid)
    assert r.status_code == 200, r.text
    body = r.json()
    assert len(body["code"].replace("-", "")) == 8 and body["validMinutes"] == 30
    assert osql("select password_hash from users where id = :u", u=_uid(world, "salesman"))[0][0] == before
    assert login(client, world.users["salesman"])["accessToken"]                # old password still works until the reset is completed
    st = osql("select status, reviewed_by, admin_notes, completed_at from password_reset_requests where id = :i", i=rid)[0]
    assert st[0] == "APPROVED" and st[1] == world.admin and st[2] == "verified by phone" and st[3] is None
    stored = osql("select code_hash from password_reset_codes where request_id = :i", i=rid)[0][0]
    assert body["code"].replace("-", "") not in stored and len(stored) == 64     # keyed hash only
    listed = [x for x in client.get(ADMIN, headers=H(client, world, "admin")).json() if x["id"] == rid][0]
    assert listed["codeActive"] is True and "code" not in listed


def test_reject_closes_the_request_and_a_new_one_can_be_made(client, world):
    _request(client, phone=world.users["salesman"])
    rid = _pending_id(client, world)
    assert client.post(f"{ADMIN}/{rid}/reject", headers=H(client, world, "admin"), json={"adminNotes": "could not verify"}).status_code == 204
    assert osql("select status, admin_notes from password_reset_requests where id = :i", i=rid)[0] == ("REJECTED", "could not verify")
    assert client.post(f"{ADMIN}/{rid}/approve", headers=H(client, world, "admin"), json={}).status_code == 409
    _request(client, phone=world.users["salesman"])
    assert [r[0] for r in _rows(world, "salesman")] == ["REJECTED", "PENDING"]


def test_an_admin_cannot_approve_their_own_request(client, world):
    _request(client, phone=world.users["admin"])
    rid = _pending_id(client, world, "admin")
    assert _approve(client, world, rid).status_code == 400
    second = osql("insert into users (full_name, phone, password_hash, role) values ('Second Admin', :p, (select password_hash from users where id = :a), 'ADMIN') returning id",
                  p="9" + str(uuid.uuid4().int)[:9], a=world.admin)[0][0]
    phone2 = osql("select phone from users where id = :i", i=second)[0][0]
    h2 = hdr(login(client, phone2)["accessToken"])
    assert client.post(f"{ADMIN}/{rid}/approve", headers=h2, json={}).status_code == 200


def test_full_flow_code_is_single_use_and_password_changes_only_then(client, world):
    _request(client, phone=world.users["salesman"])
    rid = _pending_id(client, world)
    code = _approve(client, world, rid).json()["code"]
    bad = _complete(client, world, "AAAA-BBBB")
    assert bad.status_code == 400 and bad.json()["code"] == "INVALID_RESET_CODE"
    assert client.post("/api/v1/auth/login", json={"identifier": world.users["salesman"], "password": NEW_PW}).status_code == 401
    old_session = login(client, world.users["salesman"])
    ok = _complete(client, world, code.lower())                                     # case and the dash do not matter
    assert ok.status_code == 204, ok.text
    assert client.post("/api/v1/auth/login", json={"identifier": world.users["salesman"], "password": PW}).status_code == 401
    new = client.post("/api/v1/auth/login", json={"identifier": world.users["salesman"], "password": NEW_PW})
    assert new.status_code == 200 and new.json()["user"]["mustChangePassword"] is False
    assert client.post("/api/v1/auth/refresh", json={"refreshToken": old_session["refreshToken"]}).status_code == 401   # other sessions ended
    st = osql("select status, completed_at from password_reset_requests where id = :i", i=rid)[0]
    assert st[0] == "COMPLETED" and st[1] is not None
    again = _complete(client, world, code, pw="Another-Secret-88")
    assert again.status_code == 400                                                 # a used code can not be reused
    assert client.post("/api/v1/auth/login", json={"identifier": world.users["salesman"], "password": "Another-Secret-88"}).status_code == 401
    audit = osql("select action from audit_logs where entity_id = :u and action like 'auth.reset_%'", u=_uid(world, "salesman"))
    assert {a[0] for a in audit} >= {"auth.reset_requested", "auth.reset_completed"}
    assert NEW_PW not in str(osql("select after_data from audit_logs where entity_id = :u", u=_uid(world, "salesman")))


def test_code_expires(client, world):
    _request(client, phone=world.users["salesman"])
    rid = _pending_id(client, world)
    code = _approve(client, world, rid).json()["code"]
    osql("update password_reset_codes set expires_at = now() - interval '1 minute' where request_id = :i", i=rid)
    assert _complete(client, world, code).status_code == 400
    assert client.post("/api/v1/auth/login", json={"identifier": world.users["salesman"], "password": NEW_PW}).status_code == 401
    assert osql("select status from password_reset_requests where id = :i", i=rid)[0][0] == "APPROVED"      # not completed
    fresh = _approve(client, world, rid).json()["code"]                              # the admin can issue a new one; the old one stays dead
    assert fresh != code and _complete(client, world, code).status_code == 400
    assert _complete(client, world, fresh).status_code == 204


def test_wrong_codes_burn_the_code_after_five_tries(client, world):
    _request(client, phone=world.users["salesman"])
    rid = _pending_id(client, world)
    code = _approve(client, world, rid).json()["code"]
    for _ in range(5):
        assert _complete(client, world, "ZZZZ-ZZZZ").status_code == 400
    assert _complete(client, world, code).status_code == 400                         # even the right code is refused now
    assert client.post("/api/v1/auth/login", json={"identifier": world.users["salesman"], "password": NEW_PW}).status_code == 401


def test_a_code_only_works_for_its_own_account(client, world):
    _request(client, phone=world.users["salesman"])
    rid = _pending_id(client, world)
    code = _approve(client, world, rid).json()["code"]
    other = _complete(client, world, code, who="office")
    assert other.status_code == 400
    assert client.post("/api/v1/auth/login", json={"identifier": world.users["office"], "password": NEW_PW}).status_code == 401
    assert client.post("/api/v1/auth/login", json={"identifier": world.users["office"], "password": PW}).status_code == 200


def test_rejected_or_pending_requests_cannot_be_completed(client, world):
    _request(client, phone=world.users["salesman"])
    assert _complete(client, world, "ABCD-EFGH").status_code == 400
    rid = _pending_id(client, world)
    code = _approve(client, world, rid).json()["code"]
    client.post(f"{ADMIN}/{rid}/reject", headers=H(client, world, "admin"), json={})
    assert _complete(client, world, code).status_code == 400


def test_new_password_follows_the_password_rules(client, world):
    _request(client, phone=world.users["salesman"])
    rid = _pending_id(client, world)
    code = _approve(client, world, rid).json()["code"]
    assert _complete(client, world, code, pw="srs2026").status_code == 400          # the standard temporary password is refused
    assert _complete(client, world, code, pw="abc").status_code == 422
    assert _complete(client, world, code).status_code == 204                         # the code survived the rejected passwords


def test_a_user_can_read_only_their_own_requests_at_database_level(client, world):
    from tests.conftest import app_conn, run
    _request(client, phone=world.users["salesman"])
    _request(client, phone=world.users["office"])
    with app_conn(user_id=_uid(world, "salesman"), role="SALESMAN") as c:
        assert {str(r[0]) for r in run(c, "select user_id from password_reset_requests")} == {str(_uid(world, "salesman"))}
        assert run(c, "select count(*) from password_reset_codes")[0][0] == 0
    with app_conn() as c:                                                           # no identity at all
        assert run(c, "select count(*) from password_reset_requests")[0][0] == 0


def test_existing_login_and_roles_are_unaffected(client, world):
    for who in ("admin", "office", "salesman", "cust_user1"):
        assert client.post("/api/v1/auth/login", json={"identifier": world.users[who], "password": PW}).status_code == 200
    assert client.get("/api/v1/auth/me", headers=H(client, world, "office")).json()["role"] == "OFFICE_STAFF"
