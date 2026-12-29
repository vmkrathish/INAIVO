"""Server-side input rules for the agency profile and the people forms: the server never relies on the apps having checked first."""
import os
import uuid

import pytest

from tests.conftest import hdr, login, osql

PW = "a-Fresh-and-long-passphrase-9"
PROFILE = {"legalName": "", "gstin": "33ABCDE1234F1Z5", "ownerName": "Test Owner", "district": "Salem", "displayName": "Test Agency", "addressLine1": "1 Test Street", "city": "Test City", "state": "Tamil Nadu", "postalCode": "600001",
           "phone": "9000000000", "email": "agency@example.com", "invoicePrefix": "SRS"}
LIVE = os.environ.get("INAIVO_TEST_LIVE_SCHEMA") == "1"


def admin(client, world):
    return hdr(login(client, world.users["admin"])["accessToken"])


def fields(resp):
    assert resp.status_code == 422, resp.text
    return {f["field"]: f["message"] for f in resp.json()["fields"]}


def put(client, world, **kw):
    return client.put("/api/v1/agency/profile", headers=admin(client, world), json={**PROFILE, **kw})


def phone():
    return "6" + str(uuid.uuid4().int)[:9]


# ---- agency profile -------------------------------------------------------------------------------------------------------------------------------------
def test_agency_name_is_required_and_spaces_do_not_count(client, world):
    assert "displayName" in fields(put(client, world, displayName="   "))
    assert "displayName" in fields(put(client, world, displayName=""))


@pytest.mark.parametrize("bad", ["900000000", "90000000000", "90000a0000", "+919000000000", "9000 000000"])
def test_agency_phone_must_be_exactly_ten_digits(client, world, bad):
    assert "phone" in fields(put(client, world, phone=bad))


def test_agency_phone_email_gstin_pin_when_supplied(client, world):
    assert "email" in fields(put(client, world, email="not-an-email"))
    assert "gstin" in fields(put(client, world, gstin="33ABCDE1234F1Z"))          # 14 characters
    assert "gstin" in fields(put(client, world, gstin="AAABCDE1234F1Z5"))         # wrong shape
    for pin in ("60001", "6000011", "60000A"):
        assert "postalCode" in fields(put(client, world, postalCode=pin))
    ok = put(client, world, gstin=" 33abcde1234f1z5 ", phone=" 9000000001 ")      # trimmed; GSTIN upper-cased
    assert ok.status_code == 200, ok.text
    got = client.get("/api/v1/agency/profile", headers=admin(client, world)).json()
    assert got["gstin"] == "33ABCDE1234F1Z5" and got["phone"] == "9000000001"


@pytest.mark.parametrize("key,empty", [("displayName", ""), ("ownerName", "  "), ("gstin", ""), ("gstin", None), ("phone", ""), ("email", ""), ("addressLine1", " "),
                                       ("district", ""), ("district", None), ("state", ""), ("postalCode", ""), ("countryCode", "")])
def test_agency_mandatory_fields_are_enforced_by_the_server(client, world, key, empty):
    assert key in fields(put(client, world, **{key: empty}))


def test_agency_mandatory_fields_missing_entirely_are_refused(client, world):
    r = client.put("/api/v1/agency/profile", headers=admin(client, world), json={"displayName": "Only a name"})
    assert {"ownerName", "gstin", "addressLine1", "district", "state", "postalCode", "phone", "email"} <= set(fields(r))


def test_agency_optional_fields_may_be_left_empty(client, world):
    r = put(client, world, legalName="", addressLine2=None, invoiceFooter=None)
    assert r.status_code == 200, r.text
    got = r.json()
    assert got["legalName"] == "" and got["addressLine2"] is None and got["invoiceFooter"] is None


def test_invoice_prefix_rules(client, world):
    for bad in ("", "   ", "IN V", "INV_", "TOOLONGPREFIX", "INV#"):
        assert "invoicePrefix" in fields(put(client, world, invoicePrefix=bad)), bad
    assert put(client, world, invoicePrefix="srs/24").status_code == 200
    assert client.get("/api/v1/agency/profile", headers=admin(client, world)).json()["invoicePrefix"] == "SRS/24"  # stored upper-case
    assert put(client, world, invoicePrefix="INV").status_code == 200


@pytest.mark.skipif(LIVE, reason="needs migration 0011")
def test_village_and_district_round_trip_and_blank_means_not_set(client, world):
    r = put(client, world, locality="Paranginatham", district="Kallakurichi")
    assert r.status_code == 200, r.text
    got = client.get("/api/v1/agency/profile", headers=admin(client, world)).json()
    assert got["locality"] == "Paranginatham" and got["district"] == "Kallakurichi"
    assert put(client, world, locality="  ").status_code == 200
    got = client.get("/api/v1/agency/profile", headers=admin(client, world)).json()
    assert got["locality"] is None and got["district"] == "Salem"


@pytest.mark.skipif(not LIVE, reason="only meaningful before migration 0011")
def test_village_and_district_are_refused_clearly_until_the_migration_is_applied(client, world):
    assert put(client, world).status_code == 200                                    # everything else still saves
    r = put(client, world, locality="Paranginatham")
    assert r.status_code == 400 and r.json()["code"] == "ADDRESS_DETAIL_NOT_AVAILABLE"
    assert client.get("/api/v1/agency/profile", headers=admin(client, world)).json()["locality"] is None


# ---- people forms ---------------------------------------------------------------------------------------------------------------------------------------
def customer(**kw):
    return {"fullName": "Shop Owner", "phone": phone(), "password": PW, "role": "CUSTOMER", "shopName": f"Corner Shop {phone()}", "ownerName": "Shop Owner", "address": "1 Lane",
            "city": "Town", "postalCode": "600001", **kw}


@pytest.mark.parametrize("bad", ["123456789", "12345678901", "98765abcde", "+919876543210", "", "          "])
def test_user_phone_must_be_exactly_ten_digits(client, world, bad):
    assert "phone" in fields(client.post("/api/v1/users", headers=admin(client, world), json=customer(phone=bad)))


def test_customer_required_fields_reject_empty_and_whitespace(client, world):
    for key in ("shopName", "ownerName", "address", "city", "postalCode"):
        r = client.post("/api/v1/users", headers=admin(client, world), json=customer(**{key: "   "}))
        assert r.status_code == 422, key
    assert "fullName" in fields(client.post("/api/v1/users", headers=admin(client, world), json=customer(fullName="   ")))


def test_customer_pin_gstin_email(client, world):
    h = admin(client, world)
    for pin in ("6000", "60000011", "60000X"):
        assert "postalCode" in fields(client.post("/api/v1/users", headers=h, json=customer(postalCode=pin)))
    assert "gstin" in fields(client.post("/api/v1/users", headers=h, json=customer(gstin="123")))
    assert "email" in fields(client.post("/api/v1/users", headers=h, json=customer(email="a@b")))
    ok = client.post("/api/v1/users", headers=h, json=customer(gstin="33abcde1234f1z5", email=""))     # blank e-mail = none; GSTIN normalised
    assert ok.status_code == 201, ok.text
    assert client.get(f"/api/v1/users/{ok.json()['id']}", headers=h).json()["customer"]["gstin"] == "33ABCDE1234F1Z5"


def test_update_rules_match_create_rules(client, world):
    h = admin(client, world)
    uid = client.post("/api/v1/users", headers=h, json=customer()).json()["id"]
    for key, bad in (("phone", "12345"), ("postalCode", "12"), ("shopName", "  "), ("gstin", "bad"), ("email", "nope")):
        assert key in fields(client.patch(f"/api/v1/users/{uid}", headers=h, json={key: bad})), key
    assert client.patch(f"/api/v1/users/{uid}", headers=h, json={"phone": phone(), "postalCode": "600002"}).status_code == 200
    assert osql("select count(*) from users where id = :u", u=uid)[0][0] == 1


# ---- address: District is saved; City and Village/locality are no longer edited, and omitting them keeps what is stored ---------------------------
def test_saving_without_city_or_locality_keeps_them_and_saves_district(client, world):
    first = put(client, world, city="Sankari")
    assert first.status_code == 200, first.text
    body = {k: v for k, v in {**PROFILE, "district": "Salem"}.items() if k != "city"}
    r = client.put("/api/v1/agency/profile", headers=admin(client, world), json=body)
    assert r.status_code == 200, r.text
    got = client.get("/api/v1/agency/profile", headers=admin(client, world)).json()
    assert got["city"] == "Sankari"                      # not sent, so not overwritten
    assert got["district"] == "Salem"
    row = osql("select city, district from agency_profile where id = 1")[0]
    assert tuple(row) == ("Sankari", "Salem")            # the database holds it, not just the response
