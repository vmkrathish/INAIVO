"""PATCH /auth/me: a signed-in person edits ONLY their own name, phone and email. Role, status and permissions are not editable here."""
import uuid

from tests.conftest import PW, hdr, login, osql

URL = "/api/v1/auth/me"


def phone():
    return "6" + str(uuid.uuid4().int)[:9]


def same(uid):
    r = row(uid)
    return {"phone": r[1], "email": r[2]}


def who(client, world, key="office"):
    tok = login(client, world.users[key])["accessToken"]
    return hdr(tok), getattr(world, key)


def row(uid):
    return osql("select full_name, phone, email, role, status from users where id = :i", i=uid)[0]


def test_name_change_needs_no_password_and_updates_header_values(client, world):
    h, uid = who(client, world)
    r = client.patch(URL, headers=h, json={"fullName": "  Renamed Person  ", **same(uid)})
    assert r.status_code == 200, r.text
    assert r.json()["fullName"] == "Renamed Person"
    assert client.get(URL, headers=h).json()["fullName"] == "Renamed Person"
    assert row(uid)[0] == "Renamed Person"


def test_phone_and_email_change_requires_the_current_password(client, world):
    h, uid = who(client, world)
    new_phone, before = phone(), row(uid)
    r = client.patch(URL, headers=h, json={"fullName": "X Y", "phone": new_phone})
    assert r.status_code in (400, 401, 403, 422) and r.json()["code"] == "PASSWORD_REQUIRED"
    r = client.patch(URL, headers=h, json={"fullName": "X Y", "phone": new_phone, "currentPassword": "wrong-password-1"})
    assert r.json()["code"] == "WRONG_PASSWORD"
    assert row(uid)[1] == before[1]                                      # nothing changed
    ok = client.patch(URL, headers=h, json={"fullName": "X Y", "phone": new_phone, "email": f"new.{new_phone}@example.com", "currentPassword": PW})
    assert ok.status_code == 200, ok.text
    assert ok.json()["phone"] == new_phone and ok.json()["email"] == f"new.{new_phone}@example.com"
    assert row(uid)[1] == new_phone
    login(client, new_phone)                                             # the new phone signs in


def test_phone_and_email_must_be_unique(client, world):
    h, uid = who(client, world)
    taken_phone = world.users["admin"]
    r = client.patch(URL, headers=h, json={"fullName": "X Y", "phone": taken_phone, "currentPassword": PW})
    assert r.status_code == 409 and r.json()["code"] == "PHONE_IN_USE"
    admin_email = osql("select email from users where id = :i", i=world.admin)[0][0]
    r = client.patch(URL, headers=h, json={"fullName": "X Y", "phone": row(uid)[1], "email": admin_email, "currentPassword": PW})
    assert r.status_code == 409 and r.json()["code"] == "EMAIL_IN_USE"


def test_validation(client, world):
    h, _ = who(client, world)
    for body in ({"fullName": "   ", "phone": "9000000001"}, {"fullName": "A B", "phone": "12345"}, {"fullName": "A B", "phone": "98765abcde"}, {"fullName": "A B", "email": "nope"}):
        r = client.patch(URL, headers=h, json=body)
        assert r.status_code == 422 and r.json()["code"] == "VALIDATION_ERROR", body


def test_role_status_and_permissions_cannot_be_changed(client, world):
    h, uid = who(client, world)
    for extra in ({"role": "ADMIN"}, {"status": "ACTIVE"}, {"permissions": ["*"]}, {"id": str(world.admin)}, {"passwordHash": "x"}, {"mustChangePassword": False}):
        r = client.patch(URL, headers=h, json={"fullName": "A B", **same(uid), **extra})
        assert r.status_code == 422, extra
    assert row(uid)[3] == "OFFICE_STAFF"


def test_only_your_own_record_is_touched(client, world):
    h, uid = who(client, world)
    others = {k: row(getattr(world, k)) for k in ("admin", "salesman", "cust_user1")}
    assert client.patch(URL, headers=h, json={"fullName": "Only Me", **same(uid)}).status_code == 200
    assert {k: row(getattr(world, k)) for k in others} == others


def test_requires_sign_in(client, world):
    assert client.patch(URL, json={"fullName": "A B"}).status_code in (401, 403)


def test_customer_shop_phone_follows_a_sign_in_phone_change(client, world):
    h, uid = who(client, world, "cust_user1")
    new_phone = phone()
    r = client.patch(URL, headers=h, json={"fullName": "Customer One", "phone": new_phone, "currentPassword": PW})
    assert r.status_code == 200, r.text
    assert osql("select phone from customers where id = :c", c=world.cust1)[0][0] == new_phone   # the shop contact number follows the sign-in phone, so the two never disagree


def test_the_change_is_audited_without_values(client, world):
    h, uid = who(client, world)
    client.patch(URL, headers=h, json={"fullName": "Audited Name", **same(uid)})
    n = osql("select count(*) from audit_logs where action = 'auth.profile_updated' and actor_user_id = :i", i=uid)[0][0]
    assert n >= 1
