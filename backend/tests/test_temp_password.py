"""Fixed temporary password (srs2026), forced change at first sign-in, and who may reset whose credentials."""
import uuid

from tests.conftest import osql
from tests.test_admin_features import H  # noqa: F401

DEFAULT = "srs2026"
SHOP = {"shopName": "Test Shop", "ownerName": "Owner", "address": "1 Main Road", "city": "Sankagiri", "postalCode": "637301"}


def _create(client, world, who, **kw):
    n = uuid.uuid4().int % 10**9
    body = {"fullName": "New Person", "phone": f"9{n:09d}"[:10], "role": "SALESMAN", **kw}
    return client.post("/api/v1/users", headers=H(client, world, who), json=body), body


def _login(client, phone, password):
    return client.post("/api/v1/auth/login", json={"identifier": phone, "password": password})


def test_every_role_is_created_with_the_standard_temporary_password(client, world):
    for role, extra in (("ADMIN", {}), ("OFFICE_STAFF", {}), ("SALESMAN", {}), ("CUSTOMER", SHOP)):
        r, body = _create(client, world, "admin", role=role, **extra)
        assert r.status_code == 201, (role, r.text)
        assert DEFAULT not in r.text and not [k for k in r.json() if k.lower() in ("password", "passwordhash", "temporarypassword")]   # never echoed back
        assert r.json()["mustChangePassword"] is True and r.json()["role"] == role
        login = _login(client, body["phone"], DEFAULT)
        assert login.status_code == 200 and login.json()["user"]["mustChangePassword"] is True, (role, login.text)
        stored = osql("select password_hash from users where phone = :p", p=body["phone"])[0][0]
        assert stored.startswith("$argon2") and DEFAULT not in stored               # hashed only


def test_office_staff_creates_a_customer_with_shop_route_and_default_password(client, world):
    route = osql("select id from routes limit 1")
    kw = {"routeId": str(route[0][0])} if route else {}
    r, body = _create(client, world, "office", role="CUSTOMER", **{**SHOP, "shopName": "Sankagiri Store"}, **kw)
    assert r.status_code == 201, r.text
    row = osql("select c.shop_name, c.owner_name, c.city, c.phone, u.role::text, u.must_change_password from customers c join users u on u.id = c.user_id where u.phone = :p", p=body["phone"])[0]
    assert tuple(row) == ("Sankagiri Store", "Owner", "Sankagiri", body["phone"], "CUSTOMER", True)
    assert _login(client, body["phone"], DEFAULT).status_code == 200


def test_salesman_cannot_create_users_directly_and_office_cannot_create_staff(client, world):
    assert _create(client, world, "salesman", role="CUSTOMER", **SHOP)[0].status_code == 403
    assert _create(client, world, "office", role="SALESMAN")[0].status_code == 403
    assert _create(client, world, "office", role="ADMIN")[0].status_code == 403


def test_forced_change_blocks_everything_else_until_a_new_password_is_set(client, world):
    r, body = _create(client, world, "admin")
    tok = _login(client, body["phone"], DEFAULT).json()["accessToken"]
    h = {"Authorization": f"Bearer {tok}"}
    assert client.get("/api/v1/products", headers=h).status_code in (401, 403)       # blocked until the password is changed
    same = client.post("/api/v1/auth/change-password", headers=h, json={"currentPassword": DEFAULT, "newPassword": DEFAULT})
    assert same.status_code == 400 and same.json()["code"] in ("PASSWORD_UNCHANGED", "PASSWORD_IS_DEFAULT")
    ok = client.post("/api/v1/auth/change-password", headers=h, json={"currentPassword": DEFAULT, "newPassword": "Brand-new-pass-91"})
    assert ok.status_code in (200, 204), ok.text
    assert _login(client, body["phone"], DEFAULT).status_code == 401
    assert _login(client, body["phone"], "Brand-new-pass-91").json()["user"]["mustChangePassword"] is False


def test_default_password_cannot_be_chosen_as_a_real_password(client, world):
    r, body = _create(client, world, "admin", password="Temp-password-1")
    tok = _login(client, body["phone"], "Temp-password-1").json()["accessToken"]
    bad = client.post("/api/v1/auth/change-password", headers={"Authorization": f"Bearer {tok}"}, json={"currentPassword": "Temp-password-1", "newPassword": "SRS2026"})
    assert bad.status_code == 400 and bad.json()["code"] == "PASSWORD_IS_DEFAULT"


def test_admin_reset_defaults_to_srs2026_forces_change_and_is_audited_without_the_password(client, world):
    r, body = _create(client, world, "admin")
    uid = r.json()["id"]
    tok = _login(client, body["phone"], DEFAULT).json()["accessToken"]
    client.post("/api/v1/auth/change-password", headers={"Authorization": f"Bearer {tok}"}, json={"currentPassword": DEFAULT, "newPassword": "Another-pass-77"})
    assert _login(client, body["phone"], DEFAULT).status_code == 401
    res = client.post(f"/api/v1/users/{uid}/reset-password", headers=H(client, world, "admin"), json={})
    assert res.status_code == 204 and res.text == ""
    login = _login(client, body["phone"], DEFAULT)
    assert login.status_code == 200 and login.json()["user"]["mustChangePassword"] is True
    assert _login(client, body["phone"], "Another-pass-77").status_code == 401
    audit = osql("select action, coalesce(before_data::text, '') || coalesce(after_data::text, '') from audit_logs where entity_id = :i", i=uid)
    assert any(a[0] == "user.password_reset" for a in audit)
    assert all(DEFAULT not in a[1] and "Another-pass" not in a[1] and "Custom-temp" not in a[1] and "$argon2" not in a[1] for a in audit), "no password or hash in any audit record"
    custom = client.post(f"/api/v1/users/{uid}/reset-password", headers=H(client, world, "admin"), json={"newPassword": "Custom-temp-55"})
    assert custom.status_code == 204 and _login(client, body["phone"], "Custom-temp-55").json()["user"]["mustChangePassword"] is True


def test_unauthorised_resets_are_rejected(client, world):
    r, body = _create(client, world, "admin", role="CUSTOMER", **{**SHOP, "shopName": "Reset Check Store"})
    uid = r.json()["id"]
    for who in ("office", "salesman", "cust_user1"):
        assert client.post(f"/api/v1/users/{uid}/reset-password", headers=H(client, world, who), json={}).status_code == 403, who
    assert client.post(f"/api/v1/users/{uid}/reset-password", json={}).status_code == 401
    assert _login(client, body["phone"], DEFAULT).status_code == 200            # untouched
    me = world.admin
    assert client.post(f"/api/v1/users/{me}/reset-password", headers=H(client, world, "admin"), json={}).json()["code"] == "SELF_RESET"
