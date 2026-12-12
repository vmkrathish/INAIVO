import uuid

import pytest

from app.api.deps import get_principal  # noqa: F401
from app.main import app
from app.storage.supabase import get_storage
from tests.fake_storage import Fake
from tests.conftest import PW, hdr, login, osql

PROFILE = {"legalName": "Test Legal Name", "displayName": "Test Agency", "gstin": "33ABCDE1234F1Z5", "addressLine1": "1 Test Street", "city": "Test City",
           "state": "Tamil Nadu", "postalCode": "600001", "phone": "9000000000", "email": "agency@example.com", "invoicePrefix": "SRS", "ownerName": "Test Owner", "district": "Salem"}


def tok(client, world, who):
    return login(client, world.users[who])["accessToken"]


def test_agency_profile_is_dynamic_admin_only_and_readable_by_everyone(client, world):
    admin, office, cust = tok(client, world, "admin"), tok(client, world, "office"), tok(client, world, "cust_user1")
    r = client.put("/api/v1/agency/profile", headers=hdr(admin), json=PROFILE)
    assert r.status_code == 200 and r.json()["legalName"] == "Test Legal Name" and r.json()["logoFileId"] is None
    assert client.put("/api/v1/agency/profile", headers=hdr(office), json=PROFILE).status_code == 403
    assert client.put("/api/v1/agency/profile", headers=hdr(cust), json=PROFILE).status_code == 403
    assert client.put("/api/v1/agency/profile", headers=hdr(admin), json={**PROFILE, "gstin": "BAD"}).status_code == 422
    assert client.get("/api/v1/agency/profile", headers=hdr(cust)).json()["displayName"] == "Test Agency"
    assert client.get("/api/v1/agency/profile").status_code == 401
    assert osql("select count(*) from agency_profile")[0][0] == 1  # still the single row after repeated saves
    client.put("/api/v1/agency/profile", headers=hdr(admin), json={**PROFILE, "displayName": "Renamed"})
    assert osql("select count(*) from agency_profile")[0][0] == 1


def test_account_creation_rules_by_role(client, world):
    admin, office, sales, cust = (tok(client, world, w) for w in ("admin", "office", "salesman", "cust_user1"))
    customer = {"fullName": "New Shop Owner", "phone": "8" + str(uuid.uuid4().int)[:9], "password": PW, "role": "CUSTOMER", "shopName": "New Shop",
                "ownerName": "Owner", "address": "1 Street", "city": "City", "postalCode": "600002"}
    r = client.post("/api/v1/users", headers=hdr(office), json=customer)
    assert r.status_code == 201 and r.json()["role"] == "CUSTOMER"
    assert osql("select count(*) from wallet_accounts w join customers c on c.id = w.customer_id join users u on u.id = c.user_id where u.phone = :p", p=customer["phone"])[0][0] == 1
    staff = {"fullName": "New Staff", "phone": "7" + str(uuid.uuid4().int)[:9], "password": PW, "role": "OFFICE_STAFF"}
    assert client.post("/api/v1/users", headers=hdr(office), json=staff).status_code == 403
    assert client.post("/api/v1/users", headers=hdr(sales), json=customer).status_code == 403
    assert client.post("/api/v1/users", headers=hdr(cust), json=customer).status_code == 403
    assert client.post("/api/v1/users", headers=hdr(admin), json=staff).status_code == 201
    new_admin = {**staff, "phone": "3" + str(uuid.uuid4().int)[:9], "role": "ADMIN"}
    assert client.post("/api/v1/users", headers=hdr(office), json=new_admin).status_code == 403   # only an administrator can create an administrator
    assert client.post("/api/v1/users", headers=hdr(admin), json=new_admin).status_code == 201
    assert osql("select must_change_password from users where phone = :p", p=new_admin["phone"])[0][0] is True  # a password someone else chose is always temporary
    assert client.post("/api/v1/users", headers=hdr(admin), json=staff).status_code == 409  # same phone
    for role in ("PLATFORM_ADMIN", "AGENCY_ADMIN"):  # the removed roles can never be created
        assert client.post("/api/v1/users", headers=hdr(admin), json={**staff, "phone": "6" + str(uuid.uuid4().int)[:9], "role": role}).status_code == 422
    assert client.post("/api/v1/users", headers=hdr(admin), json={**customer, "phone": "5" + str(uuid.uuid4().int)[:9], "shopName": None}).status_code == 422
    assert client.post("/api/v1/users", headers=hdr(admin), json={**staff, "phone": "4" + str(uuid.uuid4().int)[:9], "password": "short"}).status_code == 422
    assert client.get("/api/v1/users", headers=hdr(office)).status_code == 200
    assert client.get("/api/v1/users", headers=hdr(cust)).status_code == 403
    seen = client.get("/api/v1/users", headers=hdr(sales))   # a salesman's People page is Customers only (his own route's customers)
    assert seen.status_code == 200 and {u["role"] for u in seen.json()["items"]} <= {"CUSTOMER"}
    assert {u["role"] for u in client.get("/api/v1/users", headers=hdr(office)).json()["items"]} == {"CUSTOMER"}


def test_catalogue_presents_exactly_the_agreed_pricing_and_nothing_else(client, world):
    pending = world.new_product(approved=False)
    code = osql("select product_code from products where id = :p", p=world.product)[0][0]   # each product is looked up by its own code: the list is paged and every test product has the same name
    pending_code = osql("select product_code from products where id = :p", p=pending)[0][0]
    for who in ("cust_user1", "salesman", "office", "admin"):
        ids = {i["id"] for i in client.get("/api/v1/products", headers=hdr(tok(client, world, who)), params={"search": code}).json()}
        pending_ids = {i["id"] for i in client.get("/api/v1/products", headers=hdr(tok(client, world, who)), params={"search": pending_code}).json()}
        assert str(world.product) in ids and str(pending) not in ids and str(pending) not in pending_ids, who
    mine = next(i for i in client.get("/api/v1/products", headers=hdr(tok(client, world, "cust_user1")), params={"search": code}).json() if i["id"] == str(world.product))
    assert (mine["piecesPerCase"], mine["retailerCasePrice"]) == (9, "300.00")
    # nothing priced per piece for the retailer, and no intermediate (half / quarter case) prices, anywhere in the catalogue shape
    assert not [k for k in mine if "piece" in k.lower() and "price" in k.lower()]
    assert "packagingOptions" not in mine and "fullCasePrice" not in mine and not any("amount" in k.lower() for k in mine)
    assert mine["packaging"] == {"piecesPerCase": 9, "halfCasePieces": 5, "quarterCasePieces": 3}  # quantities only
    assert not any("stock" in k.lower() or "available" in k.lower() for k in mine)
    assert client.get("/api/v1/products").status_code == 401


def test_order_units_keep_the_proportional_prices_for_authorised_order_processing(client, world):
    units = client.get(f"/api/v1/products/{world.product}/order-units", headers=hdr(tok(client, world, "cust_user1"))).json()
    assert {u["unitCode"]: u["amount"] for u in units} == {"CASE": "300.00", "HALF_CASE": "166.67", "QUARTER_CASE": "100.00", "PIECE": "33.33"}
    assert {u["unitCode"]: u["pieceQuantity"] for u in units} == {"CASE": 9, "HALF_CASE": 5, "QUARTER_CASE": 3, "PIECE": 1}
    assert client.get(f"/api/v1/products/{world.product}/order-units").status_code == 401


# ---- files: signed URLs through a mocked Supabase Storage ---------------------------------------------------------------------------------------
@pytest.fixture
def fake():
    f = Fake()
    app.dependency_overrides[get_storage] = lambda: f.storage
    yield f
    app.dependency_overrides.pop(get_storage, None)


IMAGE_BYTES = {"image/png": b"\x89PNG\r\n\x1a\n" + b"\0" * 32, "image/jpeg": b"\xff\xd8\xff\xe0" + b"\0" * 32, "image/webp": b"RIFF\0\0\0\0WEBP" + b"\0" * 32}


def up(client, token, purpose="return_evidence", name="photo.jpg", mime="image/jpeg", size=1000, **extra):
    return client.post("/api/v1/files/upload-url", headers=hdr(token), json={"purpose": purpose, "filename": name, "mimeType": mime, "sizeBytes": size, **extra})


def test_upload_validation_and_who_may_upload_what(client, world, fake):
    cust, office, admin = tok(client, world, "cust_user1"), tok(client, world, "office"), tok(client, world, "admin")
    assert up(client, cust).status_code == 201
    assert up(client, cust, "agency_logo", "logo.png", "image/png").status_code == 403
    assert up(client, cust, "product_image", "p.png", "image/png").status_code == 403
    assert up(client, office, "agency_logo", "logo.png", "image/png").status_code == 403
    assert up(client, admin, "agency_logo", "logo.png", "image/png").status_code == 201
    assert up(client, admin, "invoice_pdf", "i.pdf", "application/pdf").status_code in (400, 422)   # invoice PDFs are never stored: no upload purpose exists
    assert up(client, cust, name="x.exe", mime="application/octet-stream").status_code == 415
    assert up(client, cust, name="photo.jpg", mime="image/png").status_code == 415  # extension and type disagree
    assert up(client, cust, name="doc.pdf", mime="application/pdf").status_code == 415  # not allowed for evidence
    assert up(client, admin, "agency_logo", "logo.svg", "image/svg+xml").status_code == 415
    assert up(client, cust, size=5 * 1024 * 1024 + 1).status_code == 413 and up(client, cust, size=0).status_code == 413
    assert up(client, cust, purpose="nonsense").status_code == 422
    assert client.post("/api/v1/files/upload-url", json={}).status_code == 401


def test_upload_urls_hide_the_client_file_name_and_the_service_key(client, world, fake):
    r = up(client, tok(client, world, "cust_user1"), name="../../etc/passwd.jpg")
    body = r.json()
    assert r.status_code == 201 and ".." not in body["path"] and "passwd" not in body["path"] and body["path"].startswith("return/") and body["path"].endswith(".jpg")
    assert body["bucket"] == "return-evidence" and body["method"] == "PUT" and body["uploadUrl"].startswith("https://example-project.supabase.test/storage/v1/object/upload/sign/return-evidence/")
    assert "test-service-key-not-real" not in r.text
    assert fake.calls[-1][2]["authorization"] == "Bearer test-service-key-not-real"  # the key is used server-side only
    row = osql("select original_filename, upload_status, visibility from file_assets where id = :i", i=body["fileId"])[0]
    assert row[1] == "PENDING" and row[2] == "PRIVATE"


def test_confirming_an_upload_checks_what_actually_arrived(client, world, fake):
    cust = tok(client, world, "cust_user1")
    body = up(client, cust, size=1000).json()
    assert client.post(f"/api/v1/files/{body['fileId']}/confirm", headers=hdr(cust)).status_code == 409  # nothing uploaded yet
    fake.objects[f"{body['bucket']}/{body['path']}"] = {"size": 999, "content_type": "image/jpeg"}
    assert client.post(f"/api/v1/files/{body['fileId']}/confirm", headers=hdr(cust)).status_code == 422  # wrong size: rejected and removed
    assert any(c[0] == "DELETE" for c in fake.calls)
    body = up(client, cust, size=1000).json()
    fake.objects[f"{body['bucket']}/{body['path']}"] = {"size": 1000, "content_type": "image/jpeg"}
    fake.data[f"{body['bucket']}/{body['path']}"] = IMAGE_BYTES["image/jpeg"]
    assert client.post(f"/api/v1/files/{body['fileId']}/confirm", headers=hdr(cust)).json()["uploadStatus"] == "UPLOADED"
    assert client.post(f"/api/v1/files/{body['fileId']}/confirm", headers=hdr(tok(client, world, "cust_user2"))).status_code == 404  # not their file


def uploaded(client, fake, token, **kw):
    body = up(client, token, **kw).json()
    key, mime = f"{body['bucket']}/{body['path']}", kw.get("mime", "image/jpeg")
    fake.objects[key] = {"size": kw.get("size", 1000), "content_type": mime}
    fake.data[key] = IMAGE_BYTES.get(mime, b"x")   # real picture signatures, so the logo content check has something genuine to read
    assert client.post(f"/api/v1/files/{body['fileId']}/confirm", headers=hdr(token)).status_code == 200
    return body


def test_download_urls_respect_ownership(client, world, fake):
    c1, c2, office = tok(client, world, "cust_user1"), tok(client, world, "cust_user2"), tok(client, world, "office")
    mine = uploaded(client, fake, c1)
    r = client.get(f"/api/v1/files/{mine['fileId']}/download-url", headers=hdr(c1))
    assert r.status_code == 200 and "token=download-token" in r.json()["url"] and r.json()["expiresInSeconds"] == 300
    assert client.get(f"/api/v1/files/{mine['fileId']}/download-url", headers=hdr(c2)).status_code == 404
    assert client.get(f"/api/v1/files/{mine['fileId']}/download-url", headers=hdr(office)).status_code == 200  # staff may
    pending = up(client, c1).json()
    assert client.get(f"/api/v1/files/{pending['fileId']}/download-url", headers=hdr(c1)).status_code == 404  # not uploaded yet


def test_invoice_pdfs_cannot_be_uploaded_at_all(client, world, fake):
    office = tok(client, world, "office")
    assert up(client, office, "invoice_pdf", "x.pdf", "application/pdf").status_code in (400, 422) and not fake.data


def test_the_logo_is_uploaded_dynamically_then_linked_and_shown_to_all_roles(client, world, fake):
    admin, cust = tok(client, world, "admin"), tok(client, world, "cust_user1")
    client.put("/api/v1/agency/profile", headers=hdr(admin), json=PROFILE)
    assert client.put("/api/v1/agency/logo", headers=hdr(admin), json={"fileId": str(uuid.uuid4())}).status_code == 400
    pending = up(client, admin, "agency_logo", "logo.png", "image/png", size=2000).json()
    assert client.put("/api/v1/agency/logo", headers=hdr(admin), json={"fileId": pending["fileId"]}).status_code == 400  # must be uploaded first
    logo = uploaded(client, fake, admin, purpose="agency_logo", name="logo.png", mime="image/png", size=2000)
    assert client.put("/api/v1/agency/logo", headers=hdr(admin), json={"fileId": logo["fileId"]}).json()["logoFileId"] == logo["fileId"]
    assert client.get("/api/v1/agency/profile", headers=hdr(cust)).json()["logoFileId"] == logo["fileId"]
    assert client.get(f"/api/v1/files/{logo['fileId']}/download-url", headers=hdr(cust)).status_code == 200  # shared branding
    assert client.put("/api/v1/agency/logo", headers=hdr(cust), json={"fileId": logo["fileId"]}).status_code == 403


def test_office_and_salesman_can_never_create_staff_accounts(client, world):
    admin, office, sales = (tok(client, world, w) for w in ("admin", "office", "salesman"))
    for token in (office, sales):
        for role in ("OFFICE_STAFF", "SALESMAN", "ADMIN"):
            body = {"fullName": f"Blocked {role}", "phone": "7" + str(uuid.uuid4().int)[:9], "password": PW, "role": role}
            assert client.post("/api/v1/users", headers=hdr(token), json=body).status_code == 403
    assert osql("select count(*) from users where full_name like 'Blocked %'")[0][0] == 0
    ok = client.post("/api/v1/users", headers=hdr(admin), json={"fullName": "Allowed Staff", "phone": "7" + str(uuid.uuid4().int)[:9], "password": PW, "role": "SALESMAN"})
    assert ok.status_code == 201


def test_agency_bank_details_are_admin_only_validated_editable_and_never_in_the_staff_card(client, world):
    admin, office, sales = tok(client, world, "admin"), tok(client, world, "office"), tok(client, world, "salesman")
    bank = {"bankName": "Test Bank", "bankAccountNumber": "1002 0030 0400", "bankIfsc": "test0abc123"}
    r = client.put("/api/v1/agency/profile", headers=hdr(admin), json={**PROFILE, **bank})
    assert r.status_code == 200, r.text
    j = r.json()
    assert j["bankName"] == "Test Bank" and j["bankAccountNumber"] == "100200300400" and j["bankIfsc"] == "TEST0ABC123"    # spaces removed, IFSC upper-cased
    assert client.put("/api/v1/agency/profile", headers=hdr(office), json={**PROFILE, **bank}).status_code == 403                     # ordinary users cannot change it
    card = client.get("/api/v1/agency/profile", headers=hdr(office)).json()
    assert "bankAccountNumber" not in card and "bankIfsc" not in card and "bankName" not in card                                       # staff identity card never carries bank data
    assert "bankAccountNumber" not in client.get("/api/v1/agency/profile", headers=hdr(sales)).json()
    for bad in ({"bankIfsc": "TESX001234"}, {"bankIfsc": "TST0001234X"}, {"bankAccountNumber": "12ab"}, {"bankAccountNumber": "123"}, {"bankName": "<b>x</b>"}):
        assert client.put("/api/v1/agency/profile", headers=hdr(admin), json={**PROFILE, **bank, **bad}).status_code == 422, bad
    # editable: clearing a field stores nothing (never a placeholder)
    r = client.put("/api/v1/agency/profile", headers=hdr(admin), json={**PROFILE, "bankName": "Other Bank", "bankAccountNumber": "", "bankIfsc": ""})
    assert r.status_code == 200 and r.json()["bankAccountNumber"] is None and r.json()["bankIfsc"] is None and r.json()["bankName"] == "Other Bank"
    assert osql("select bank_name, bank_account_number, bank_ifsc from agency_profile where id = 1")[0] == ("Other Bank", None, None)
    client.put("/api/v1/agency/profile", headers=hdr(admin), json=PROFILE)
    osql("update agency_profile set bank_name = null, bank_account_number = null, bank_ifsc = null where id = 1")
